# frozen_string_literal: true

# app/services/speech_service/gemini_speech.rb
#
# Gemini transcription provider: batch STT (audio file / URL) and live STT via
# the Gemini Live API session. Contract mirrors AzureSpeech: {text:} on success,
# {error:} on failure.

require "net/http"
require "json"
require "uri"
require "base64"
require "tmpdir"
require "fileutils"

module SpeechService
  class GeminiSpeech < Base
    LOG_PREFIX = "[GeminiSpeech]".freeze
    OPEN_TIMEOUT_SECONDS = 20
    READ_TIMEOUT_SECONDS = 300
    FILE_POLL_SECONDS = 1
    FILE_POLL_ATTEMPTS = 60
    CHUNK_SECONDS = 120
    LONG_AUDIO_SECONDS = 150
    TRANSIENT_RETRY_SLEEP_SECONDS = 3
    MAX_INLINE_BYTES = 15 * 1024 * 1024

    AUDIO_MIME_TYPES = {
      ".wav" => "audio/wav",
      ".mp3" => "audio/mp3",
      ".m4a" => "audio/mp4",
      ".mp4" => "audio/mp4",
      ".aac" => "audio/aac",
      ".ogg" => "audio/ogg",
      ".oga" => "audio/ogg",
      ".opus" => "audio/ogg",
      ".flac" => "audio/flac",
      ".webm" => "audio/webm",
      ".aiff" => "audio/aiff",
      ".aif" => "audio/aiff",
      ".3gp" => "audio/3gpp",
      ".amr" => "audio/amr"
    }.freeze

    def initialize
      @api_key = AppConfig::GEMINI_API_KEY
      @last_http_status = nil
    end

    def start_live_stt(language: nil, on_event:, socket: nil, custom_vocabulary: [])
      GeminiSession.new(
        language: language,
        on_event: on_event,
        socket: socket,
        custom_vocabulary: custom_vocabulary
      ).tap(&:start)
    end

    def speech_to_text_from_file(audio:, language: nil)
      return { error: provider_error_message } if @api_key.blank?

      bytes, filename = read_audio(audio)
      return { error: provider_error_message } if bytes.blank?

      transcribe_bytes(bytes, filename, language)
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} STT Error: #{e.message}")
      { error: provider_error_message }
    end

    def speech_to_text_from_url(audio_url:, language: nil)
      return { error: provider_error_message } if @api_key.blank?

      bytes = download_audio(audio_url)
      return { error: provider_error_message } if bytes.blank?

      filename = File.basename(URI.parse(audio_url.to_s).path.to_s)
      transcribe_bytes(bytes, filename, language)
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} STT Error: #{e.message}")
      { error: provider_error_message }
    end

    private

    def transcribe_bytes(bytes, filename, language = nil)
      mime_type = AUDIO_MIME_TYPES[File.extname(filename.to_s).downcase]

      if mime_type.nil?
        bytes = transcode_to_wav(bytes)
        mime_type = "audio/wav"
      end
      return { error: provider_error_message } if bytes.blank?

      duration = audio_duration_seconds(bytes)
      if duration && duration > LONG_AUDIO_SECONDS
        return transcribe_in_chunks(bytes, filename, language)
      end

      transcribe_single(bytes, mime_type, filename, language)
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} STT Error: #{e.message}")
      { error: provider_error_message }
    end

    def transcribe_single(bytes, mime_type, filename, language)
      uploaded = nil

      part = if bytes.bytesize <= MAX_INLINE_BYTES
        build_audio_part(bytes, mime_type)
      else
        uploaded = upload_file(bytes, mime_type, filename)
        return { error: provider_error_message } unless uploaded

        { "fileData" => { "mimeType" => uploaded["mimeType"].presence || mime_type, "fileUri" => uploaded["uri"] } }
      end

      models = candidate_models

      models.each_with_index do |model, index|
        payload = build_stt_payload(part, language, model: model)
        response = post_json_with_retry("models/#{model}:generateContent", payload)
        text = extract_text(response)
        if text.present?
          return {
            text: text,
            model: model,
            duration_seconds: audio_duration_seconds(bytes),
            usage: response.is_a?(Hash) ? response["usageMetadata"] : nil
          }.compact
        end

        if index < models.size - 1
          Rails.logger.warn("#{LOG_PREFIX} #{model} returned no text - falling back to #{models[index + 1]}")
        end
      end

      { error: provider_error_message }
    ensure
      delete_file(uploaded) if uploaded.present?
    end

    def transcribe_in_chunks(bytes, filename, language)
      dir = Dir.mktmpdir("#{AppConfig::APP_SLUG}_stt_chunks")
      chunk_paths = split_audio_to_dir(bytes, CHUNK_SECONDS, dir)
      return transcribe_single(bytes, "audio/wav", filename, language) if chunk_paths.blank?

      Rails.logger.info("#{LOG_PREFIX} long audio -> transcribing in #{chunk_paths.length} chunks")
      resolved_model = nil
      texts = []
      failed_chunks = 0
      usage_totals = {
        AiConstants::UsageKeys::PROMPT_TOKEN_COUNT => 0,
        AiConstants::UsageKeys::CANDIDATES_TOKEN_COUNT => 0,
        AiConstants::UsageKeys::THOUGHTS_TOKEN_COUNT => 0,
        AiConstants::UsageKeys::CACHED_CONTENT_TOKEN_COUNT_CAMEL => 0,
        AiConstants::UsageKeys::TOTAL_TOKEN_COUNT => 0
      }

      chunk_paths.each_with_index do |chunk_path, chunk_idx|
        chunk = File.binread(chunk_path)
        order = candidate_models(preferred: resolved_model)

        text = ""
        order.each do |model|
          payload = build_stt_payload(build_audio_part(chunk, "audio/wav"), language, model: model)
          response = post_json_with_retry("models/#{model}:generateContent", payload)
          text = extract_text(response)
          if text.present?
            resolved_model = model
            accumulate_usage!(usage_totals, response["usageMetadata"]) if response.is_a?(Hash)
            break
          end
          Rails.logger.warn("#{LOG_PREFIX} chunk #{chunk_idx + 1}/#{chunk_paths.length} empty on #{model}")
        end

        if text.blank?
          failed_chunks += 1
          Rails.logger.warn("#{LOG_PREFIX} chunk #{chunk_idx + 1}/#{chunk_paths.length} failed on every model")
          next
        end

        texts << text
      end

      return { error: provider_error_message } if texts.empty? || failed_chunks > (chunk_paths.length / 2.0)

      joined = texts.join(" ").strip
      return { error: provider_error_message } if joined.blank?

      has_usage = usage_totals[AiConstants::UsageKeys::PROMPT_TOKEN_COUNT].positive? ||
                  usage_totals[AiConstants::UsageKeys::CANDIDATES_TOKEN_COUNT].positive?
      {
        text: joined,
        model: resolved_model,
        duration_seconds: audio_duration_seconds(bytes),
        usage: has_usage ? usage_totals : nil
      }.compact
    ensure
      remove_entry_quietly(dir)
    end

    def build_audio_part(bytes, mime_type)
      { "inlineData" => { "mimeType" => mime_type, "data" => Base64.strict_encode64(bytes) } }
    end

    STT_INSTRUCTION = <<~TXT.freeze
      Transcribe this audio verbatim. Output only the transcript text.
      Do not add commentary, headings, speaker labels, or translations.
      #{SpeechConstants::Mmi::TRANSCRIPTION_RULES}
    TXT

    def build_stt_payload(part, language, model:)
      instruction = "#{STT_INSTRUCTION.strip} #{SpeechService::MmiLanguage.language_hint_sentence(language)}"

      payload = {
        "contents" => [ { "role" => "user", "parts" => [ { "text" => instruction }, part ] } ]
      }
      if model.to_s.include?("transcribe")
        payload["generationConfig"] = {
          "audioTranscriptionConfig" => {
            "languageCodes" => SpeechService::MmiLanguage.language_codes_for(language)
          }
        }
      end
      payload
    end

    def candidate_models(preferred: nil)
      explicit = [ preferred, stt_model, fallback_model ].filter_map { |m| m.to_s.strip.presence }.uniq
      dynamic = Ai::ModelDeprecationService.fallback_candidates(
        provider: AiConstants::Provider::GEMINI,
        current_model: stt_model
      )
      combined = (explicit + dynamic).uniq
      cooled, healthy = combined.partition do |model|
        Ai::ModelDeprecationService.in_quota_cooldown?(AiConstants::Provider::GEMINI, model)
      end
      (healthy + cooled).first(5)
    end

    def accumulate_usage!(totals, usage)
      return unless usage.is_a?(Hash)

      totals.each_key do |key|
        totals[key] += usage[key].to_i
      end
    end

    def audio_duration_seconds(bytes)
      dir = Dir.mktmpdir("#{AppConfig::APP_SLUG}_stt_probe")
      input = File.join(dir, "probe.audio")
      File.binwrite(input, bytes)
      output = IO.popen(
        [ "ffprobe", "-v", "error", "-show_entries", "format=duration",
          "-of", "default=noprint_wrappers=1:nokey=1", input ],
        &:read
      ).to_s.strip
      output.present? ? output.to_f : nil
    rescue => e
      Rails.logger.warn("#{LOG_PREFIX} Duration probe failed: #{e.message}")
      nil
    ensure
      remove_entry_quietly(dir)
    end

    def split_audio_to_dir(bytes, segment_seconds, dir)
      input = File.join(dir, "input.audio")
      File.binwrite(input, bytes)

      system(
        "ffmpeg", "-y", "-i", input,
        "-f", "segment", "-segment_time", segment_seconds.to_s,
        "-ac", "1", "-ar", "16000",
        File.join(dir, "chunk_%03d.wav"),
        out: File::NULL, err: File::NULL
      )

      Dir.glob(File.join(dir, "chunk_*.wav")).sort
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Chunking failed: #{e.message}")
      []
    end

    def remove_entry_quietly(dir)
      FileUtils.remove_entry(dir) if dir && Dir.exist?(dir)
    rescue StandardError
      nil
    end

    def read_audio(audio)
      file = audio.respond_to?(:tempfile) ? audio.tempfile : audio
      return [ nil, nil ] if file.blank?

      file.rewind if file.respond_to?(:rewind)
      bytes = file.respond_to?(:read) ? file.read : File.binread(file.path)
      filename = if audio.respond_to?(:original_filename)
        audio.original_filename
      elsif file.respond_to?(:path)
        File.basename(file.path)
      end

      [ bytes.to_s.b, filename.to_s ]
    end

    def download_audio(audio_url)
      uri = URI.parse(audio_url.to_s)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT_SECONDS
      http.read_timeout = READ_TIMEOUT_SECONDS

      response = http.request(Net::HTTP::Get.new(uri.request_uri))
      response.code.to_i == 200 ? response.body.to_s.b : nil
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Download Error: #{e.message}")
      nil
    end

    def transcode_to_wav(bytes)
      require "tempfile"
      require "open3"

      input = Tempfile.new([ "#{AppConfig::APP_SLUG}_gstt_in", ".bin" ])
      output = Tempfile.new([ "#{AppConfig::APP_SLUG}_gstt_out", ".wav" ])
      input.binmode
      input.write(bytes)
      input.flush

      _stdout, _stderr, status = Open3.capture3(
        "ffmpeg", "-y", "-i", input.path,
        "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le",
        output.path
      )
      return nil unless status.success?

      output.binmode
      wav = output.read
      wav.blank? ? nil : wav
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Transcode Error: #{e.message}")
      nil
    ensure
      input&.close!
      output&.close!
    end

    def upload_file(bytes, mime_type, filename)
      start_response = http_post(
        "#{base_url}/upload/v1beta/files",
        headers: {
          "Content-Type" => "application/json",
          "X-Goog-Upload-Protocol" => "resumable",
          "X-Goog-Upload-Command" => "start",
          "X-Goog-Upload-Header-Content-Length" => bytes.bytesize.to_s,
          "X-Goog-Upload-Header-Content-Type" => mime_type
        },
        body: { "file" => { "display_name" => filename.presence || "audio" } }.to_json
      )
      upload_url = start_response && start_response["x-goog-upload-url"]
      return nil if upload_url.blank?

      upload_response = http_post(
        upload_url,
        headers: {
          "Content-Type" => mime_type,
          "X-Goog-Upload-Command" => "upload, finalize",
          "X-Goog-Upload-Offset" => "0"
        },
        body: bytes
      )
      return nil unless upload_response&.code.to_i == 200

      file = JSON.parse(upload_response.body.to_s)["file"]
      return nil if file.blank?
      return file if wait_for_active(file["name"])

      Rails.logger.error("#{LOG_PREFIX} Uploaded file never became ACTIVE: #{file['name']}")
      nil
    rescue JSON::ParserError => e
      Rails.logger.error("#{LOG_PREFIX} Upload Parse Error: #{e.message}")
      nil
    end

    def wait_for_active(name)
      FILE_POLL_ATTEMPTS.times do
        file = get_json("#{base_url}/v1beta/#{name}")
        state = file && file["state"]
        return true if state == "ACTIVE"
        return false if state == "FAILED"

        sleep FILE_POLL_SECONDS
      end
      false
    end

    def delete_file(file)
      name = file["name"]
      return if name.blank?

      http_request(Net::HTTP::Delete, "#{base_url}/v1beta/#{name}")
    rescue => e
      Rails.logger.info("#{LOG_PREFIX} File cleanup skipped: #{e.message}")
    end

    def post_json(path, payload)
      response = http_post(
        "#{base_url}/v1beta/#{path}",
        headers: { "Content-Type" => "application/json" },
        body: payload.to_json
      )
      code = response&.code.to_i
      @last_http_status = response ? code : nil
      unless code == 200
        Rails.logger.error("#{LOG_PREFIX} API #{@last_http_status || 'no-response'}: #{response&.body.to_s[0, 300]}")
        return nil
      end

      JSON.parse(response.body.to_s)
    rescue JSON::ParserError => e
      Rails.logger.error("#{LOG_PREFIX} Parse Error: #{e.message}")
      nil
    end

    def post_json_with_retry(path, payload, attempts: 2)
      model = path[%r{\Amodels/([^:]+):}, 1]
      attempts.times do |index|
        response = post_json(path, payload)
        return response if response

        status = @last_http_status
        if status == 429
          Ai::ModelDeprecationService.mark_quota_cooldown!(provider: AiConstants::Provider::GEMINI, model: model) if model.present?
          break
        end

        transient = status.nil? || status >= 500
        break unless transient && index < attempts - 1

        sleep(TRANSIENT_RETRY_SLEEP_SECONDS)
      end
      nil
    end

    def get_json(url)
      response = http_request(Net::HTTP::Get, url)
      return nil unless response&.code.to_i == 200

      JSON.parse(response.body.to_s)
    rescue JSON::ParserError
      nil
    end

    def http_post(url, headers:, body:)
      http_request(Net::HTTP::Post, url, headers: headers, body: body)
    end

    def http_request(klass, url_string, headers: {}, body: nil)
      uri = URI.parse(url_string)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT_SECONDS
      http.read_timeout = READ_TIMEOUT_SECONDS

      request = klass.new(uri.request_uri)
      request["x-goog-api-key"] = @api_key
      headers.each { |key, value| request[key] = value }
      request.body = body if body

      http.request(request)
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} HTTP Error: #{e.message}")
      nil
    end

    def extract_text(response)
      return "" unless response.is_a?(Hash)

      if response["error"].present?
        Rails.logger.error("#{LOG_PREFIX} API Error: #{response['error'].to_json[0, 400]}")
        return ""
      end

      parts = Array(response.dig("candidates", 0, "content", "parts")).reject { |part| part["thought"] == true }
      transcript = parts.filter_map { |part| part.dig("audioTranscription", "text").presence }
      return transcript.join(" ").strip if transcript.any?

      parts.filter_map { |part| part["text"].presence }.join.strip
    end

    def provider_error_message
      MessageService::Speech.t(MessageService::Speech::PROVIDER_ERROR)
    end

    def base_url
      Ai::Providers::Gemini.native_base_url
    end

    def stt_model
      SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_STT_MODEL).to_s.strip
    end

    def fallback_model
      SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_FALLBACK_MODEL).to_s.strip
    end
  end
end
