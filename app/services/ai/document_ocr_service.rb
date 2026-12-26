# frozen_string_literal: true

require "base64"
require "json"
require "net/http"
require "uri"

# app/services/ai/document_ocr_service.rb
# Uses Gemini multimodal vision to extract readable text from scanned PDFs and
# analyze uploaded images (including SVG rasterization to PNG with text fallback).
module Ai
  class DocumentOcrService
    class Error < StandardError; end
    class TransientError < Error; end

    LOG_PREFIX = "[Ai::DocumentOcrService]".freeze
    MAX_INLINE_BYTES = 15 * 1024 * 1024
    MAX_VISION_DIMENSION = 1600
    OPTIMIZE_THRESHOLD_BYTES = 1 * 1024 * 1024
    CONVERT_TO_JPEG_EXTENSIONS = %w[heic heif bmp].freeze
    TIMEOUT_SECONDS = 45
    MAX_TRANSIENT_FALLBACKS = Ai::RunService::MAX_TRANSIENT_FALLBACKS
    TRANSIENT_HTTP_STATUSES = Ai::Providers::Base::TRANSIENT_HTTP_STATUSES
    NETWORK_ERRORS = [
      Timeout::Error,
      Net::OpenTimeout,
      Net::ReadTimeout,
      Errno::EINVAL,
      Errno::ECONNRESET,
      EOFError,
      Net::HTTPBadResponse,
      Net::HTTPHeaderSyntaxError,
      Net::ProtocolError,
      SocketError,
      OpenSSL::SSL::SSLError
    ].freeze
    OCR_PROMPT = <<~PROMPT.strip.freeze
      Extract ALL readable text from this document or image verbatim.
      Preserve headings, bullet points, table rows, numbers, dates, emails, URLs, code, and names in their original language and script.
      When Burmese/Myanmar text is present, output strictly in standard Myanmar Unicode script (never Zawgyi encoding and never Latin romanization), while keeping mixed English or foreign terms verbatim in their original script.
      Return ONLY the extracted text without commentary or markdown code fences.
    PROMPT

    IMAGE_ANALYSIS_PROMPT = <<~PROMPT.strip.freeze
      Analyze this image thoroughly so an assistant can answer any question about it:
      1. Briefly describe what is visibly shown (subjects, objects, scene, layout, charts, diagrams, UI elements, and notable visual details).
      2. Transcribe ALL readable text verbatim, preserving headings, lists, tables, numbers, dates, emails, URLs, code, and names in their original language and script.
      When Burmese/Myanmar text is present, output strictly in standard Myanmar Unicode script (never Zawgyi encoding and never Latin romanization), while keeping mixed English or foreign terms verbatim in their original script.
      Return plain structured text without markdown code fences.
    PROMPT

    MIME_TYPES = {
      "pdf"  => "application/pdf",
      "png"  => "image/png",
      "jpg"  => "image/jpeg",
      "jpeg" => "image/jpeg",
      "webp" => "image/webp",
      "gif"  => "image/gif",
      "heic" => "image/heic",
      "heif" => "image/heif",
      "bmp"  => "image/bmp"
    }.freeze

    def self.supported?(extension)
      ext = extension.to_s.downcase.delete(".")
      ext == "svg" || MIME_TYPES.key?(ext)
    end

    def self.prepare_image_bytes(path:, extension:)
      return nil if path.blank? || !File.exist?(path)

      ext = extension.to_s.downcase.delete(".")
      if ext == "svg"
        png_bytes = rasterize_svg_to_png(path)
        return nil if png_bytes.blank? || png_bytes.bytesize > MAX_INLINE_BYTES

        return { mime_type: "image/png", bytes: png_bytes }
      end

      mime_type = MIME_TYPES[ext]
      return nil unless mime_type && ext != "pdf"

      size = File.size(path)
      return nil if size.zero? || size > MAX_INLINE_BYTES

      if CONVERT_TO_JPEG_EXTENSIONS.include?(ext) || size > OPTIMIZE_THRESHOLD_BYTES
        optimized = optimize_raster_image(path)
        return { mime_type: "image/jpeg", bytes: optimized } if optimized.present?
      end

      { mime_type: mime_type, bytes: File.binread(path) }
    rescue StandardError => e
      Rails.logger.warn("#{LOG_PREFIX} prepare_image_bytes failed for .#{extension}: #{e.message}")
      nil
    end

    def self.optimize_raster_image(path)
      require "vips"
      image = Vips::Image.thumbnail(
        path,
        MAX_VISION_DIMENSION,
        height: MAX_VISION_DIMENSION,
        size: :down
      )
      bytes = image.write_to_buffer(".jpg", Q: 85, strip: true)
      bytes if bytes.present? && bytes.bytesize <= MAX_INLINE_BYTES
    rescue StandardError, LoadError => e
      Rails.logger.debug("#{LOG_PREFIX} libvips vision image optimization skipped: #{e.message}")
      nil
    end
    private_class_method :optimize_raster_image

    def self.extract_svg_text(path)
      return nil if path.blank? || !File.exist?(path)

      raw = File.binread(path, 500_000).to_s.force_encoding("UTF-8").scrub(" ")
      return nil if raw.blank?

      without_code = raw.gsub(%r{<(script|style)\b[^>]*>.*?</\1>}im, " ")
      labels = without_code.scan(%r{<(?:title|desc|text|tspan)\b[^>]*>(.*?)</(?:title|desc|text|tspan)>}im)
                           .map { |match| match[0].gsub(%r{<[^>]+>}, " ").gsub(/\s+/, " ").strip }
                           .reject(&:blank?)
      aria_labels = without_code.scan(/\b(?:aria-label|alt)="([^"]+)"/i)
                                .map { |match| match[0].strip }
                                .reject(&:blank?)
      combined = (labels + aria_labels).uniq.join("\n")
      return nil if combined.blank?

      combined
        .gsub("&amp;", "&")
        .gsub("&lt;", "<")
        .gsub("&gt;", ">")
        .gsub("&quot;", '"')
        .gsub("&apos;", "'")
        .truncate(DocumentExtractionService::MAX_CHARS, omission: "…")
    rescue StandardError => e
      Rails.logger.warn("#{LOG_PREFIX} extract_svg_text failed: #{e.message}")
      nil
    end

    def self.rasterize_svg_to_png(path)
      begin
        require "vips"
        png = Vips::Image.new_from_file(path).write_to_buffer(".png")
        return png if png.present?
      rescue StandardError, LoadError => e
        Rails.logger.debug("#{LOG_PREFIX} libvips SVG rasterization unavailable: #{e.message}")
      end

      return nil unless DocumentExtractionService.binary_available?("rsvg-convert")

      out = nil
      IO.popen([ "rsvg-convert", "-f", "png", path ], "rb", err: File::NULL) do |io|
        out = io.read(MAX_INLINE_BYTES + 1)
      end
      out if out.present? && out.bytesize <= MAX_INLINE_BYTES
    rescue StandardError => e
      Rails.logger.warn("#{LOG_PREFIX} rsvg-convert SVG rasterization failed: #{e.message}")
      nil
    end
    private_class_method :rasterize_svg_to_png

    def self.extract(path:, extension:, user: nil, metadata: {})
      return nil if path.blank? || !File.exist?(path)

      ext = extension.to_s.downcase.delete(".")
      return nil unless supported?(ext)

      mime_type = nil
      raw_bytes = nil

      if ext == "pdf"
        size = File.size(path)
        return nil if size.zero? || size > MAX_INLINE_BYTES

        mime_type = MIME_TYPES["pdf"]
        raw_bytes = File.binread(path)
      else
        prepared = prepare_image_bytes(path: path, extension: ext)
        if prepared.nil?
          return ext == "svg" ? extract_svg_text(path) : nil
        end

        mime_type = prepared[:mime_type]
        raw_bytes = prepared[:bytes]
      end

      api_key = AppConfig::GEMINI_API_KEY.to_s.strip
      return (ext == "svg" ? extract_svg_text(path) : nil) if api_key.blank?

      encoded = Base64.strict_encode64(raw_bytes)
      primary_model = SettingService.get(SettingConstants::Keys::AI_GEMINI_MODEL).to_s.strip.presence ||
                      Ai::ModelDeprecationService.ranked_chat_models(provider: AiConstants::Provider::GEMINI).first
      return (ext == "svg" ? extract_svg_text(path) : nil) if primary_model.blank?

      base_url = Ai::Providers::Gemini.native_base_url
      prompt = ext == "pdf" ? OCR_PROMPT : IMAGE_ANALYSIS_PROMPT
      active_model = primary_model
      tried_models = [ active_model ]
      fallback_queue = nil
      transient_fallbacks_used = 0

      if Ai::ModelDeprecationService.in_quota_cooldown?(AiConstants::Provider::GEMINI, active_model)
        fallback_queue = Ai::ModelDeprecationService.fallback_candidates(
          provider: AiConstants::Provider::GEMINI,
          current_model: primary_model
        )
        healthy_candidate = fallback_queue.find do |model|
          !Ai::ModelDeprecationService.in_quota_cooldown?(AiConstants::Provider::GEMINI, model) &&
            !tried_models.include?(model)
        end
        if healthy_candidate.present?
          fallback_queue.delete(healthy_candidate)
          Rails.logger.warn(
            "#{LOG_PREFIX} OCR model #{active_model} is in quota cooldown; skipping directly to #{healthy_candidate}"
          )
          tried_models << healthy_candidate
          active_model = healthy_candidate
        end
      end

      loop do
        result = perform_gemini_request(
          api_key: api_key,
          base_url: base_url,
          model: active_model,
          prompt: prompt,
          mime_type: mime_type,
          encoded: encoded
        )

        if result[:ok]
          text = result[:text].to_s
          if user.present?
            Ai::RunService.record_direct_run!(
              user: user,
              feature: AiConstants::RunFeature::OCR,
              provider: AiConstants::Provider::GEMINI,
              model: active_model,
              status: text.present? ? AiConstants::RunStatus::COMPLETED : AiConstants::RunStatus::FAILED,
              output_chars: text.length,
              usage: result[:usage],
              latency_ms: result[:latency_ms],
              error: text.blank? ? "empty ocr output" : nil,
              metadata: metadata
            )
          end
          return text.truncate(DocumentExtractionService::MAX_CHARS, omission: "…") if text.present?

          return ext == "svg" ? extract_svg_text(path) : nil
        end

        detail = [
          (result[:http_status].present? ? "HTTP #{result[:http_status]}" : nil),
          result[:raw_error].presence
        ].compact.join(": ").truncate(800)

        if result[:quota_exceeded]
          Ai::ModelDeprecationService.mark_quota_cooldown!(
            provider: AiConstants::Provider::GEMINI,
            model: active_model
          )
        end

        if user.present?
          Ai::RunService.record_direct_run!(
            user: user,
            feature: AiConstants::RunFeature::OCR,
            provider: AiConstants::Provider::GEMINI,
            model: active_model,
            status: AiConstants::RunStatus::FAILED,
            latency_ms: result[:latency_ms],
            error: detail,
            metadata: metadata
          )
        end

        if result[:deprecated_model]
          Ai::ModelDeprecationService.mark_deprecated!(
            provider: AiConstants::Provider::GEMINI,
            model: active_model
          )
          fallback_queue ||= Ai::ModelDeprecationService.fallback_candidates(
            provider: AiConstants::Provider::GEMINI,
            current_model: primary_model
          )
          next_model = shift_untried_model(fallback_queue, tried_models)
          if next_model.present?
            Rails.logger.warn("#{LOG_PREFIX} Deprecated OCR model #{active_model} (#{detail}); retrying with #{next_model}")
            tried_models << next_model
            active_model = next_model
            next
          end
        elsif result[:transient_error] && transient_fallbacks_used < MAX_TRANSIENT_FALLBACKS
          fallback_queue ||= Ai::ModelDeprecationService.fallback_candidates(
            provider: AiConstants::Provider::GEMINI,
            current_model: primary_model
          )
          next_model = shift_untried_model(fallback_queue, tried_models)
          if next_model.present?
            transient_fallbacks_used += 1
            Rails.logger.warn(
              "#{LOG_PREFIX} Transient OCR error on #{active_model} (#{detail}); retrying with fallback model #{next_model} " \
              "(#{transient_fallbacks_used}/#{MAX_TRANSIENT_FALLBACKS})"
            )
            tried_models << next_model
            active_model = next_model
            next
          end
        end

        if ext == "svg"
          svg_text = extract_svg_text(path)
          return svg_text if svg_text.present?
        end

        if result[:transient_error]
          raise TransientError, "OCR provider temporarily unavailable on #{active_model} (#{detail})"
        end

        Rails.logger.warn("#{LOG_PREFIX} failed for .#{extension} on #{active_model}: #{detail}")
        return nil
      end
    rescue TransientError
      raise
    rescue StandardError => e
      if user.present?
        Ai::RunService.record_direct_run!(
          user: user,
          feature: AiConstants::RunFeature::OCR,
          provider: AiConstants::Provider::GEMINI,
          model: active_model || primary_model || SettingService.get(SettingConstants::Keys::AI_GEMINI_MODEL).to_s.strip.presence || "unknown",
          status: AiConstants::RunStatus::FAILED,
          error: "#{e.class}: #{e.message}".truncate(300),
          metadata: metadata
        )
      end
      Rails.logger.warn("#{LOG_PREFIX} failed for .#{extension}: #{e.message}")
      nil
    end

    def self.perform_gemini_request(api_key:, base_url:, model:, prompt:, mime_type:, encoded:)
      uri = URI.parse("#{base_url}/v1beta/models/#{model}:generateContent?key=#{URI.encode_www_form_component(api_key)}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = 10
      http.read_timeout = TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Content-Type"] = "application/json"
      request.body = {
        contents: [
          {
            role: "user",
            parts: [
              { text: prompt },
              { inlineData: { mimeType: mime_type, data: encoded } }
            ]
          }
        ],
        generationConfig: { temperature: 0.1 }
      }.to_json

      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      response = http.request(request)
      latency_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round

      if response.code == "200"
        body = JSON.parse(response.body)
        parts = body.dig("candidates", 0, "content", "parts")
        text = Array(parts).filter_map { |p| p["text"] if p.is_a?(Hash) }.join("\n").strip
        return { ok: true, text: text, usage: body["usageMetadata"], latency_ms: latency_ms }
      end

      http_status = response.code.to_i
      raw_error = extract_error_message(response.body) || "HTTP #{response.code}"
      {
        ok: false,
        http_status: http_status,
        raw_error: raw_error,
        deprecated_model: model_deprecated_response?(http_status, raw_error),
        quota_exceeded: (http_status == 429),
        transient_error: TRANSIENT_HTTP_STATUSES.include?(http_status),
        latency_ms: latency_ms
      }
    rescue JSON::ParserError => e
      latency_ms = started_at ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round : nil
      {
        ok: false,
        http_status: nil,
        raw_error: "#{e.class}: #{e.message}",
        deprecated_model: false,
        transient_error: true,
        latency_ms: latency_ms
      }
    rescue *NETWORK_ERRORS => e
      latency_ms = started_at ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round : nil
      {
        ok: false,
        http_status: nil,
        raw_error: "#{e.class}: #{e.message}",
        deprecated_model: false,
        transient_error: true,
        latency_ms: latency_ms
      }
    end
    private_class_method :perform_gemini_request

    def self.shift_untried_model(queue, tried_models)
      return nil if queue.nil?

      while (candidate = queue.shift)
        next if tried_models.include?(candidate)
        next if Ai::ModelDeprecationService.deprecated?(AiConstants::Provider::GEMINI, candidate)

        return candidate
      end

      nil
    end
    private_class_method :shift_untried_model

    def self.extract_error_message(body)
      return nil if body.blank?

      parsed = JSON.parse(body)
      entry = parsed.is_a?(Array) ? parsed.first : parsed
      return nil unless entry.is_a?(Hash)

      error = entry["error"]
      (error.is_a?(Hash) ? error["message"] : error.to_s.presence) || entry["message"]
    rescue JSON::ParserError
      nil
    end
    private_class_method :extract_error_message

    def self.model_deprecated_response?(http_status, message)
      return false unless [ 400, 404, 410 ].include?(http_status)
      return false if message.blank?

      text = message.to_s
      if [ 404, 410 ].include?(http_status)
        return text.match?(/models?\/|not found|deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported)|does not exist|not supported for generatecontent/i)
      end

      text.match?(/(?:model|models\/).*(?:deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported))|(?:deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported)).*(?:model|models\/)/i)
    end
    private_class_method :model_deprecated_response?
  end
end
