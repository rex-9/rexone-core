# frozen_string_literal: true

# app/services/document_extraction_service.rb
#
# Best-effort text extraction for uploaded documents (PDF via poppler's
# pdftotext, DOCX/XLSX/PPTX via unzip, legacy DOC/XLS/PPT via format sniffing,
# catdoc/xls2csv/catppt/antiword/textutil, and pure-Ruby OLE2 fallback, RTF,
# and plain-text formats) so chat AI can read allowed document extensions.
# Never raises; returns nil when nothing readable can be extracted.
class DocumentExtractionService
  MAX_CHARS = 120_000
  READ_BYTES = 2_000_000

  PLAIN_TEXT_EXTENSIONS = %w[
    txt text md markdown csv tsv json xml log yml yaml ini cfg conf
  ].freeze

  OLE2_SIGNATURE = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b.freeze
  ZIP_SIGNATURE = "PK\x03\x04".b.freeze

  OLE2_NOISE_PATTERNS = [
    /\ARoot Entry\z/i,
    /\AWordDocument\z/i,
    /\ACompObj\z/i,
    /\AObjectPool\z/i,
    /\A(?:Document)?SummaryInformation\z/i,
    /\AMicrosoft (?:Office )?(?:Word|Excel|PowerPoint)\b/i,
    /\A\d+Table\z/i,
    /\AData\z/i,
    /\AWorkbook\z/i,
    /\APowerPoint Document\z/i,
    /\ACurrent User\z/i,
    /\APictures\z/i,
    /\ANormal(?:\.dotm?)?\z/i,
    /\ADefault Paragraph Font\z/i,
    /\ATable Normal\z/i,
    /\ANo List\z/i,
    /\ATimes New Roman\z/i,
    /\ACalibri\z/i,
    /\AArial\z/i
  ].freeze

  def self.extract(file:, extension:, content_type: nil)
    extract_with_info(file: file, extension: extension, content_type: content_type)&.dig(:text)
  end

  def self.extract_with_info(file:, extension:, content_type: nil)
    path = file_path(file)
    return nil if path.blank? || !File.exist?(path)

    ext = extension.to_s.downcase
    text =
      case ext
      when "pdf" then extract_pdf(path)
      when "docx" then extract_docx(path)
      when "xlsx" then extract_xlsx(path)
      when "pptx" then extract_pptx(path)
      when "doc", "xls", "ppt" then extract_legacy_office(path, ext)
      when "rtf" then extract_rtf(path)
      else
        if PLAIN_TEXT_EXTENSIONS.include?(ext) ||
           content_type.to_s.downcase.start_with?("text/")
          read_text(path)
        end
      end

    return nil if text.blank?

    cleaned = text.force_encoding("UTF-8").scrub(" ")
    cleaned = cleaned.gsub(/[ \t]+\n/, "\n").gsub(/\n{3,}/, "\n\n").strip
    return nil if cleaned.blank?

    original_chars = cleaned.length
    truncated = original_chars > MAX_CHARS
    final_text = truncated ? cleaned.truncate(MAX_CHARS, omission: "…") : cleaned
    {
      text: final_text,
      truncated: truncated,
      original_chars: original_chars
    }
  rescue StandardError => e
    Rails.logger.warn("[DocumentExtraction] #{e.class}: #{e.message}")
    nil
  end

  def self.file_path(file)
    if file.respond_to?(:tempfile) && file.tempfile
      file.tempfile.path
    elsif file.respond_to?(:path)
      file.path
    end
  end
  private_class_method :file_path

  def self.extract_pdf(path)
    return nil unless binary_available?("pdftotext")

    out = nil
    IO.popen([ "pdftotext", "-q", "-layout", path, "-" ], err: File::NULL) do |io|
      out = io.read(READ_BYTES)
    end
    out.presence
  end
  private_class_method :extract_pdf

  def self.extract_docx(path)
    entries = unzip_list(path)
    header_entries = entries.select { |name| name.match?(%r{\Aword/header\d*\.xml\z}) }.sort
    footer_entries = entries.select { |name| name.match?(%r{\Aword/footer\d*\.xml\z}) }.sort

    sections = []
    header_entries.each do |entry|
      text = strip_office_xml(unzip_entry(path, entry), break_tags: %r{</w:p>|<w:br\s*/?>})
      sections << text if text.present?
    end

    body_xml = unzip_entry(path, "word/document.xml")
    body_text = strip_office_xml(body_xml, break_tags: %r{</w:p>|<w:br\s*/?>})
    sections << body_text if body_text.present?

    footer_entries.each do |entry|
      text = strip_office_xml(unzip_entry(path, entry), break_tags: %r{</w:p>|<w:br\s*/?>})
      sections << text if text.present?
    end

    sections.join("\n\n").presence
  end
  private_class_method :extract_docx

  def self.extract_xlsx(path)
    entries = unzip_list(path)
    return nil if entries.empty?

    shared_strings = []
    shared_raw_text = nil
    if entries.include?("xl/sharedStrings.xml")
      shared_xml = unzip_entry(path, "xl/sharedStrings.xml").to_s
      shared_strings = parse_xlsx_shared_strings(shared_xml)
      shared_raw_text = strip_office_xml(shared_xml, break_tags: %r{</si>|</t>})
    end

    sheet_entries = entries.select { |name| name.match?(%r{\Axl/worksheets/sheet\d+\.xml\z}) }
                           .sort_by { |name| name[/sheet(\d+)\.xml/, 1].to_i }

    used_shared_ref = false
    sections = []
    sheet_entries.each do |entry|
      sheet_number = entry[/sheet(\d+)\.xml/, 1]
      sheet_xml = unzip_entry(path, entry).to_s
      rows, referenced_shared = parse_xlsx_sheet_rows(sheet_xml, shared_strings)
      used_shared_ref ||= referenced_shared

      if rows.any?
        sections << "Sheet #{sheet_number}\n#{rows.join("\n")}"
      else
        fallback = strip_office_xml(sheet_xml, break_tags: %r{</row>|</c>})
        sections << "Sheet #{sheet_number}\n#{fallback}" if fallback.present?
      end
    end

    if shared_raw_text.present? && !used_shared_ref
      sections.unshift(shared_raw_text)
    end

    sections.join("\n\n").presence
  end
  private_class_method :extract_xlsx

  def self.parse_xlsx_shared_strings(shared_xml)
    shared_xml.to_s.scan(%r{<si\b[^>]*>(.*?)</si>}m).map do |match|
      strip_office_xml(match[0], break_tags: %r{<t\b[^>]*>}).to_s.gsub(/\s+/, " ").strip
    end
  end
  private_class_method :parse_xlsx_shared_strings

  def self.parse_xlsx_sheet_rows(sheet_xml, shared_strings)
    referenced_shared = false
    rows = []

    sheet_xml.to_s.scan(%r{<row\b[^>]*>(.*?)</row>}m).each do |row_match|
      cells = []
      row_match[0].scan(%r{<c\b([^>]*)>(.*?)</c>}m).each do |attrs, body|
        cell_type = attrs[/\bt="([^"]+)"/, 1]
        value = if cell_type == "s"
          idx_raw = body[%r{<v\b[^>]*>(.*?)</v>}m, 1]
          next if idx_raw.nil?

          referenced_shared = true
          shared_strings[idx_raw.strip.to_i].to_s
        elsif (inline = body[%r{<is\b[^>]*>(.*?)</is>}m, 1])
          strip_office_xml(inline, break_tags: %r{<t\b[^>]*>}).to_s
        else
          raw_val = body[%r{<v\b[^>]*>(.*?)</v>}m, 1]
          raw_val ? decode_xml_entities(raw_val).strip : ""
        end

        clean_val = value.to_s.gsub(/\s+/, " ").strip
        cells << clean_val if clean_val.present?
      end

      rows << cells.join(" | ") if cells.any?
    end

    [ rows, referenced_shared ]
  end
  private_class_method :parse_xlsx_sheet_rows

  def self.extract_pptx(path)
    entries = unzip_list(path)
    slide_entries = entries.select { |name| name.match?(%r{\Appt/slides/slide\d+\.xml\z}) }
                           .sort_by { |name| name[/slide(\d+)\.xml/, 1].to_i }
    return nil if slide_entries.empty?

    slides = slide_entries.filter_map.with_index(1) do |entry, number|
      slide_xml = unzip_entry(path, entry)
      slide_text = strip_office_xml(slide_xml, break_tags: %r{</a:p>|</p>|<a:br\s*/?>})
      next if slide_text.blank?

      "Slide #{number}\n#{slide_text}"
    end

    slides.join("\n\n").presence
  end
  private_class_method :extract_pptx

  def self.extract_legacy_office(path, ext)
    head = File.binread(path, 512).to_s

    if head.start_with?(ZIP_SIGNATURE)
      return case ext
             when "doc" then extract_docx(path)
             when "xls" then extract_xlsx(path)
             when "ppt" then extract_pptx(path)
             end
    end

    stripped_head = head.lstrip
    return extract_rtf(path) if stripped_head.start_with?("{\\rtf")

    if stripped_head.match?(/\A<(?:!doctype|html|xml|\?xml)/i)
      return extract_html_document(path)
    end

    if looks_like_plain_text?(path)
      return read_text(path).presence
    end

    cli_text = extract_legacy_office_via_cli(path, ext)
    return cli_text if cli_text.present?

    extract_ole2_text(path)
  end
  private_class_method :extract_legacy_office

  def self.extract_legacy_office_via_cli(path, ext)
    commands = case ext
    when "doc"
      [
        [ "catdoc", "-w", path ],
        [ "antiword", path ],
        [ "textutil", "-convert", "txt", "-stdout", path ]
      ]
    when "xls"
      [ [ "xls2csv", path ] ]
    when "ppt"
      [ [ "catppt", path ] ]
    else
      []
    end

    commands.each do |cmd|
      next unless binary_available?(cmd.first)

      out = nil
      IO.popen(cmd, err: File::NULL) do |io|
        out = io.read(READ_BYTES)
      end
      cleaned = out.to_s.strip
      return cleaned if cleaned.present?
    rescue StandardError
      next
    end

    nil
  end
  private_class_method :extract_legacy_office_via_cli

  def self.extract_html_document(path)
    raw = File.binread(path, READ_BYTES).to_s.force_encoding("UTF-8").scrub(" ")
    return nil if raw.blank?

    without_scripts = raw.gsub(%r{<(script|style)\b[^>]*>.*?</\1>}im, " ")
    strip_office_xml(without_scripts, break_tags: %r{</?(?:p|div|tr|br|li|h[1-6]|td|th)\b[^>]*>})
  end
  private_class_method :extract_html_document

  def self.looks_like_plain_text?(path)
    sample = File.binread(path, 4_096).to_s
    return false if sample.blank? || sample.include?("\x00".b)

    utf8 = sample.dup.force_encoding("UTF-8")
    return false unless utf8.valid_encoding?

    printable = utf8.chars.count { |ch| ch.ord >= 32 || ch == "\n" || ch == "\r" || ch == "\t" }
    (printable.to_f / utf8.length) > 0.85
  end
  private_class_method :looks_like_plain_text?

  def self.extract_ole2_text(path)
    raw = File.binread(path, READ_BYTES).to_s.b
    return nil if raw.blank?

    chunks = []

    utf16_bytes = raw.length.even? ? raw : raw[0...-1]
    utf16_bytes.scan(/(?:(?:[\x20-\x7E\x0A\x0D\x09]\x00)|(?:[\x00-\xFF][\x10\xAA])){5,}/n).each do |run|
      decoded = run.dup.force_encoding("UTF-16LE").encode("UTF-8", invalid: :replace, undef: :replace, replace: "").strip
      next if decoded.length < 5 || ole2_noise?(decoded)

      chunks << decoded
    end

    if chunks.join(" ").length < 40
      raw.scan(/[\x20-\x7E]{5,}/n).each do |run|
        text = run.dup.force_encoding("UTF-8").scrub(" ").strip
        next if text.length < 5 || ole2_noise?(text)

        chunks << text
      end
    end

    chunks.uniq.join("\n").presence
  end
  private_class_method :extract_ole2_text

  def self.ole2_noise?(text)
    stripped = text.to_s.strip
    return true if stripped.blank?
    return true if OLE2_NOISE_PATTERNS.any? { |pattern| pattern.match?(stripped) }
    return true if stripped.match?(/\A[A-Za-z0-9+\/=]{40,}\z/)

    false
  end
  private_class_method :ole2_noise?

  def self.extract_rtf(path)
    raw = File.binread(path, READ_BYTES).to_s.force_encoding("UTF-8").scrub(" ")
    return nil if raw.blank?

    text = raw
           .gsub(/\{\\(?:fonttbl|colortbl|stylesheet|info|pict|object)[^{}]*(?:\{[^{}]*\}[^{}]*)*\}/m, " ")
           .gsub(/\\par\b|\\line\b/, "\n")
           .gsub(/\\tab\b/, " ")
           .gsub(/\\'[0-9a-fA-F]{2}/, "")
           .gsub(/\\[a-zA-Z]+-?\d* ?/, "")
           .tr("{}", "")
    text.presence
  end
  private_class_method :extract_rtf

  def self.unzip_list(path)
    return [] unless binary_available?("unzip")

    out = nil
    IO.popen([ "unzip", "-Z1", path ], err: File::NULL) do |io|
      out = io.read
    end
    out.to_s.lines.map(&:strip).reject(&:blank?)
  end
  private_class_method :unzip_list

  def self.unzip_entry(path, entry)
    return nil unless binary_available?("unzip")

    xml = nil
    IO.popen([ "unzip", "-p", path, entry ], err: File::NULL) do |io|
      xml = io.read(READ_BYTES)
    end
    xml.presence
  end
  private_class_method :unzip_entry

  def self.strip_office_xml(xml, break_tags:)
    decode_xml_entities(
      xml.to_s
         .gsub(break_tags, "\n")
         .gsub(%r{<[^>]+>}, " ")
    ).gsub(/[ \t]{2,}/, " ").presence
  end
  private_class_method :strip_office_xml

  def self.decode_xml_entities(text)
    text.to_s
        .gsub("&amp;", "&")
        .gsub("&lt;", "<")
        .gsub("&gt;", ">")
        .gsub("&quot;", '"')
        .gsub("&apos;", "'")
  end
  private_class_method :decode_xml_entities

  def self.read_text(path)
    File.binread(path, READ_BYTES).to_s
  end
  private_class_method :read_text

  def self.binary_available?(name)
    @binary_cache ||= {}
    return @binary_cache[name] unless @binary_cache[name].nil?

    executable = name.to_s
    found = executable.present? && !executable.include?(File::SEPARATOR) &&
            ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |dir|
              next false if dir.empty?

              candidate = File.join(dir, executable)
              File.executable?(candidate) && !File.directory?(candidate)
            end

    @binary_cache[name] = found
  end
end
