# frozen_string_literal: true

# app/services/speech_service/gemini_session.rb
#
# Live STT session over the Gemini Live API (BidiGenerateContent WebSocket).
# Mirrors SpeechService::Session (Azure) so SpeechLiveChannel cannot tell the
# providers apart:
#   * write_audio(bytes) - raw PCM16 mono @16k chunks from the client
#   * idle? / stop - same semantics (idle timeout, brief final flush)
# Events emitted:
#   {type: "partial", text:}  - cumulative interim transcription
#   {type: "final",   text:}  - normalized sentence for a completed turn
#   {type: "error",   error:} - provider failure

require "json"
require "base64"

module SpeechService
  class GeminiSession
    LOG_PREFIX = "[GeminiSession]".freeze
    LIVE_PATH = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent".freeze
    AUDIO_MIME_TYPE = "audio/pcm;rate=16000".freeze
    FINAL_FLUSH_SECONDS = 2.5
    POLL_SECONDS = 0.2
    MAX_CONSECUTIVE_RECONNECTS = 5
    MAX_PENDING_FRAMES = 30
    ROTATION_RETRY_BASE_SECONDS = 1.0
    ROTATION_RETRY_MAX_SECONDS = 4.0
    HANDSHAKE_TIMEOUT_SECONDS = 10.0
    SILENT_STALL_SECONDS = 45.0

    def initialize(language:, on_event:, socket: nil, custom_vocabulary: [])
      @language = language
      @on_event = on_event
      @socket = socket
      @custom_vocabulary = Array(custom_vocabulary).filter_map { |term| term.to_s.strip.presence }.uniq.first(1000)
      @guard = SpeechService::LiveTranscriptGuard.new
      @active_model = configured_live_model
      @model_switched = false
      @mutex = Mutex.new
      @stopped = false
      @starting = false
      @rotating = false
      @rotation_scheduled = false
      @rotation_thread = nil
      @open = !socket.nil?
      @setup_sent = false
      @preopened_socket = nil
      @pending_frames = []
      @pending_final = nil
      @audio_sent = false
      @reconnect_attempts = 0
      now = monotonic_now
      @last_audio_at = now
      @session_started_at = now
      @connect_started_at = now
      @last_server_message_at = now
      @active_audio_since = nil
    end

    def wait_for_rotation
      thread = @mutex.synchronize { @rotation_thread }
      thread&.join if thread && Thread.current != thread
    end

    def stopped?
      @mutex.synchronize { @stopped }
    end

    def start
      if AppConfig::GEMINI_API_KEY.blank? && @socket.nil?
        emit_error(MessageService::Speech.t(MessageService::Speech::LIVE_NOT_CONFIGURED))
        @stopped = true
        return self
      end

      if @socket.nil?
        @mutex.synchronize { @starting = true }
        new_socket = open_socket
        @mutex.synchronize do
          @starting = false
          if @stopped
            new_socket&.close
          else
            @socket = new_socket
            if @preopened_socket == new_socket || socket_already_open?(new_socket)
              @preopened_socket = nil
              activate_current_socket!(force_open: true)
            end
          end
        end
      end
      self
    rescue LoadError => e
      @mutex.synchronize { @starting = false }
      Rails.logger.error("#{LOG_PREFIX} Start Error: #{e.message}")
      emit_error(MessageService::Speech.t(MessageService::Speech::LIVE_NOT_CONFIGURED))
      @stopped = true
      self
    rescue => e
      @mutex.synchronize { @starting = false }
      Rails.logger.error("#{LOG_PREFIX} Start Error: #{e.message}")
      emit_error(provider_error_message)
      @stopped = true
      self
    end

    def write_audio(bytes)
      return if @stopped || bytes.blank?

      if session_expired?
        trigger_async_rotation!(reason: "max_session_seconds")
      elsif handshake_stalled?
        trigger_async_rotation!(reason: "handshake_timeout")
      elsif silent_stall?
        trigger_async_rotation!(reason: "silent_stall")
      end

      now = monotonic_now
      @last_audio_at = now
      @audio_sent = true
      frame = audio_message(bytes.to_s.b)

      should_rotate = false
      fatal_error = false

      @mutex.synchronize do
        return if @stopped

        if @open && @socket
          @active_audio_since ||= now
          begin
            @socket.send(frame)
          rescue => e
            Rails.logger.error("#{LOG_PREFIX} Write Error: #{e.message}")
            if @reconnect_attempts < MAX_CONSECUTIVE_RECONNECTS
              @reconnect_attempts += 1
              @open = false
              enqueue_pending_frame(frame)
              should_rotate = true
            else
              fatal_error = true
            end
          end
        else
          enqueue_pending_frame(frame)
        end
      end

      if should_rotate
        trigger_async_rotation!(reason: "write_error")
      elsif fatal_error
        emit_error(provider_error_message)
        stop
      end
    end

    def idle?
      monotonic_now - @last_audio_at >= SpeechConstants::Live.idle_timeout_seconds
    end

    def stop
      return if @stopped

      end_audio_stream
      await_final_phrase
      @stopped = true
      @socket&.close
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Close Error: #{e.message}")
    end

    def end_audio_stream
      socket_to_notify = nil
      @mutex.synchronize do
        @active_audio_since = nil
        return if @stopped || !@open || @socket.nil? || !@audio_sent

        socket_to_notify = @socket
      end
      socket_to_notify.send(JSON.generate("realtimeInput" => { "audioStreamEnd" => true }))
    rescue => e
      Rails.logger.info("#{LOG_PREFIX} audioStreamEnd skipped: #{e.message}")
    end

    def cancel
      socket_to_close = nil
      @mutex.synchronize do
        return if @stopped

        @stopped = true
        @pending_final = nil
        socket_to_close = @socket
        @socket = nil
        @open = false
      end
      close_socket_safely(socket_to_close, send_end: false)
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Cancel Error: #{e.message}")
    end

    def mark_open
      @mutex.synchronize do
        return if @stopped || @socket.nil?

        activate_current_socket!(force_open: true)
      end
    end

    def handle_raw_message(payload)
      data = JSON.parse(payload.to_s)
      return unless data.is_a?(Hash)

      @mutex.synchronize do
        @last_server_message_at = monotonic_now
        @active_audio_since = nil
        @reconnect_attempts = 0 unless data["error"].present?
      end

      if data["goAway"].present?
        Rails.logger.info("#{LOG_PREFIX} Received goAway; scheduling seamless socket rotation")
        trigger_async_rotation!(reason: "go_away") unless @stopped || @rotating
      end

      if data["error"].present?
        Rails.logger.error("#{LOG_PREFIX} Socket Error Payload: #{data['error'].to_json[0, 500]}")
        if !@stopped && !@rotating && @reconnect_attempts < MAX_CONSECUTIVE_RECONNECTS
          @reconnect_attempts += 1
          switch_to_fallback_model!(reason: "provider_error")
          trigger_async_rotation!(reason: "provider_error", drop_pending_audio: true, drop_pending_final: true)
        else
          emit_error(provider_error_message)
        end
        return
      end

      server = data["serverContent"]
      return unless server.is_a?(Hash)

      interim = server.dig("interimInputTranscription", "text").presence
      if interim
        checked = @guard.check_partial(interim)
        if checked[:poisoned]
          Rails.logger.warn("#{LOG_PREFIX} Repetition loop detected in interim caption; rotating live session")
          @pending_final = nil
          trigger_async_rotation!(reason: "repetition_loop", drop_pending_audio: true, drop_pending_final: true)
          return
        end
        if checked[:text].present?
          @pending_final = checked[:text]
          emit(type: SpeechConstants::Live::TYPE_PARTIAL, text: checked[:text])
        end
      end

      final = server.dig("inputTranscription", "text").presence
      if final
        @pending_final = nil
        checked = @guard.check_final(final)
        emit(type: SpeechConstants::Live::TYPE_FINAL, text: checked[:text]) if checked[:text].present?
        if checked[:poisoned]
          Rails.logger.warn("#{LOG_PREFIX} Repetition loop detected in final caption; rotating live session")
          trigger_async_rotation!(reason: "repetition_loop", drop_pending_audio: true, drop_pending_final: true)
          return
        end
      end

      if (server["generationComplete"] || server["turnComplete"]) && @pending_final.present?
        promoted = @pending_final
        @pending_final = nil
        checked = @guard.check_final(promoted)
        emit(type: SpeechConstants::Live::TYPE_FINAL, text: checked[:text]) if checked[:text].present?
        if checked[:poisoned]
          Rails.logger.warn("#{LOG_PREFIX} Repetition loop detected on turn close; rotating live session")
          trigger_async_rotation!(reason: "repetition_loop", drop_pending_audio: true, drop_pending_final: true)
        end
      end
    rescue JSON::ParserError => e
      Rails.logger.error("#{LOG_PREFIX} Parse Error: #{e.message}")
    end

    private

    def open_socket
      require "websocket-client-simple"

      on_open = method(:handle_socket_open_for)
      on_message = method(:handle_socket_message_for)
      on_socket_error = method(:handle_socket_error_for)
      on_socket_close = method(:handle_socket_close_for)

      socket = WebSocket::Client::Simple.connect(websocket_uri.to_s)
      socket.on(:open) { on_open.call(socket) }
      socket.on(:message) { |message| on_message.call(socket, message.data.to_s) }
      socket.on(:error) { |error| on_socket_error.call(socket, error) }
      socket.on(:close) { |event| on_socket_close.call(socket, event) }
      socket
    end

    def handle_socket_open_for(socket)
      @mutex.synchronize do
        return if @stopped

        if @socket.nil? && (@rotating || @starting)
          @preopened_socket = socket
          return
        end
        return unless socket == @socket

        activate_current_socket!(force_open: true)
      end
    end

    def handle_socket_message_for(socket, payload)
      return unless active_socket?(socket)

      handle_raw_message(payload)
    end

    def handle_socket_error_for(socket, error)
      Rails.logger.error("#{LOG_PREFIX} Socket Error: #{error}")
      return if @stopped || @rotating || !active_socket?(socket)

      if @reconnect_attempts >= MAX_CONSECUTIVE_RECONNECTS
        Rails.logger.error("#{LOG_PREFIX} Exceeded max reconnect attempts after error (#{MAX_CONSECUTIVE_RECONNECTS})")
        emit_error(provider_error_message)
        @stopped = true
        return
      end

      @reconnect_attempts += 1
      trigger_async_rotation!(reason: "socket_error", drop_pending_audio: true, drop_pending_final: true)
    end

    def handle_socket_close_for(socket, event)
      return unless active_socket?(socket)

      handle_socket_close(event)
    end

    def active_socket?(socket)
      @mutex.synchronize { !@stopped && socket == @socket }
    end

    def activate_current_socket!(force_open: false)
      return if @stopped || @socket.nil? || @setup_sent

      is_open = force_open || @open || socket_already_open?(@socket)
      return unless is_open

      now = monotonic_now
      @open = true
      @setup_sent = true
      @session_started_at = now
      @last_server_message_at = now
      @active_audio_since = nil
      @reconnect_attempts = 0

      @socket.send(setup_message)
      @pending_frames.each { |frame| @socket.send(frame) }
      @pending_frames.clear
    end

    def socket_already_open?(socket)
      socket.respond_to?(:open?) && socket.open?
    end

    def enqueue_pending_frame(frame)
      @pending_frames.shift if @pending_frames.length >= MAX_PENDING_FRAMES
      @pending_frames << frame
    end

    def handshake_stalled?
      @mutex.synchronize do
        !@stopped && !@rotating && !@open && !@socket.nil? &&
          (monotonic_now - @connect_started_at) >= HANDSHAKE_TIMEOUT_SECONDS
      end
    end

    def session_expired?
      max_seconds = SpeechConstants::Live.max_session_seconds
      return false if max_seconds <= 0

      (monotonic_now - @session_started_at) >= max_seconds
    end

    def silent_stall?
      @mutex.synchronize do
        return false unless @open && !@rotating && !@stopped && @active_audio_since

        now = monotonic_now
        (now - @active_audio_since) >= SILENT_STALL_SECONDS &&
          (now - @last_server_message_at) >= SILENT_STALL_SECONDS
      end
    end

    def prepare_rotation_handoff(drop_pending_audio: false, drop_pending_final: false)
      pending_to_emit = nil
      handoff = @mutex.synchronize do
        if @stopped || @rotating
          @rotation_scheduled = false
          return nil
        end

        @rotating = true
        @rotation_scheduled = false
        old_socket = @socket
        should_send_end = @open && !old_socket.nil? && @audio_sent
        @open = false
        @setup_sent = false
        @preopened_socket = nil
        @socket = nil
        @active_audio_since = nil
        @session_started_at = monotonic_now
        @pending_frames.clear if drop_pending_audio

        if @pending_final.present?
          pending_to_emit = @pending_final unless drop_pending_final
          @pending_final = nil
        end

        @guard.reset!

        { old_socket: old_socket, should_send_end: should_send_end }
      end

      if pending_to_emit.present?
        checked = SpeechService::LiveTranscriptGuard.sanitize_utterance(pending_to_emit)
        emit(type: SpeechConstants::Live::TYPE_FINAL, text: checked[:text]) if checked[:text].present?
      end

      handoff
    end

    def trigger_async_rotation!(reason:, drop_pending_audio: false, drop_pending_final: false)
      handoff = prepare_rotation_handoff(
        drop_pending_audio: drop_pending_audio,
        drop_pending_final: drop_pending_final
      )
      return unless handoff

      thread = Thread.new do
        perform_socket_rotation!(
          reason: reason,
          old_socket: handoff[:old_socket],
          should_send_end: handoff[:should_send_end]
        )
      end
      @mutex.synchronize { @rotation_thread = thread }
    end

    def handle_socket_close(event)
      Rails.logger.info("#{LOG_PREFIX} Socket closed: #{event.inspect[0, 200]}")
      return if @stopped || @rotating

      if @reconnect_attempts >= MAX_CONSECUTIVE_RECONNECTS
        Rails.logger.error("#{LOG_PREFIX} Exceeded max consecutive reconnect attempts (#{MAX_CONSECUTIVE_RECONNECTS})")
        emit_error(provider_error_message)
        @stopped = true
        return
      end

      @reconnect_attempts += 1
      switch_to_fallback_model!(reason: "unexpected_close") if !@audio_sent || @reconnect_attempts >= 2
      rotate_socket!(reason: "unexpected_close", drop_pending_audio: true, drop_pending_final: true)
    end

    def rotate_socket!(reason:, drop_pending_audio: false, drop_pending_final: false)
      handoff = prepare_rotation_handoff(
        drop_pending_audio: drop_pending_audio,
        drop_pending_final: drop_pending_final
      )
      return unless handoff

      perform_socket_rotation!(
        reason: reason,
        old_socket: handoff[:old_socket],
        should_send_end: handoff[:should_send_end]
      )
    end

    def perform_socket_rotation!(reason:, old_socket:, should_send_end:)
      Rails.logger.info("#{LOG_PREFIX} Rotating upstream WebSocket (reason=#{reason})")
      close_socket_safely(old_socket, send_end: should_send_end)
      new_socket = open_socket_with_retries(reason: reason)

      @mutex.synchronize do
        if new_socket.nil?
          @rotating = false
          @rotation_scheduled = false
          unless @stopped
            @stopped = true
            emit_error(provider_error_message)
          end
        elsif @stopped
          new_socket&.close
          @rotating = false
          @rotation_scheduled = false
        else
          @socket = new_socket
          @connect_started_at = monotonic_now
          if @preopened_socket == new_socket || socket_already_open?(new_socket)
            @preopened_socket = nil
            activate_current_socket!(force_open: true)
          end
          @rotating = false
          @rotation_scheduled = false
        end
      end
    rescue => e
      @mutex.synchronize do
        @rotating = false
        @rotation_scheduled = false
      end
      Rails.logger.error("#{LOG_PREFIX} Rotation Error (#{reason}): #{e.message}")
      emit_error(provider_error_message) unless @stopped
    end

    def open_socket_with_retries(reason:)
      attempts = 0
      loop do
        break nil if @stopped

        attempts += 1
        begin
          @mutex.synchronize { @connect_started_at = monotonic_now }
          return open_socket
        rescue => e
          Rails.logger.warn("#{LOG_PREFIX} Rotation connect attempt #{attempts}/#{MAX_CONSECUTIVE_RECONNECTS} failed (#{reason}): #{e.message}")
          return nil if @stopped || attempts >= MAX_CONSECUTIVE_RECONNECTS

          delay = [ ROTATION_RETRY_BASE_SECONDS * attempts, ROTATION_RETRY_MAX_SECONDS ].min
          sleep(delay)
        end
      end
    end

    def close_socket_safely(socket, send_end:)
      return if socket.nil?

      socket.send(JSON.generate("realtimeInput" => { "audioStreamEnd" => true })) if send_end
      socket.close
    rescue => e
      Rails.logger.info("#{LOG_PREFIX} Previous socket close skipped: #{e.message}")
    end

    def websocket_uri
      uri = URI.parse(LIVE_PATH)
      uri.query = URI.encode_www_form(key: AppConfig::GEMINI_API_KEY)
      uri
    end

    def configured_live_model
      SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_MODEL).to_s.strip
    end

    def switch_to_fallback_model!(reason:)
      return if @model_switched

      current = @active_model.to_s.sub(%r{\Amodels/}, "").strip
      fallback = resolve_fallback_live_model(current)
      return if fallback.blank? || fallback == current

      @active_model = fallback
      @model_switched = true
      Rails.logger.warn("#{LOG_PREFIX} Switching live STT model #{current} -> #{fallback} (reason=#{reason})")
    end

    def resolve_fallback_live_model(current)
      configured = SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_FALLBACK_MODEL)
                                 .to_s.sub(%r{\Amodels/}, "").strip
      if configured.present? &&
          configured != current &&
          !Ai::ModelDeprecationService.deprecated?(AiConstants::Provider::GEMINI, configured)
        return configured
      end

      Ai::ModelDeprecationService.live_transcribe_fallback_candidates(
        provider: AiConstants::Provider::GEMINI,
        current_model: current
      ).first
    end

    def setup_message
      model = @active_model.to_s.strip.presence || configured_live_model
      model = "models/#{model}" unless model.start_with?("models/")

      transcription = {
        "languageCodes" => SpeechService::MmiLanguage.language_codes_for(@language)
      }
      transcription["mode"] = "VERBATIM" if AiConstants::Provider.supports_verbatim_live_transcription?(model)
      transcription["customVocabulary"] = @custom_vocabulary if @custom_vocabulary.any?

      JSON.generate(
        "setup" => {
          "model" => model,
          "generationConfig" => {
            "responseModalities" => [ "TEXT" ]
          },
          "inputAudioTranscription" => transcription,
          "realtimeInputConfig" => {
            "automaticActivityDetection" => {
              "silenceDurationMs" => 1200,
              "prefixPaddingMs" => 250
            }
          }
        }
      )
    end

    def audio_message(bytes)
      JSON.generate(
        "realtimeInput" => {
          "audio" => {
            "mimeType" => AUDIO_MIME_TYPE,
            "data" => Base64.strict_encode64(bytes)
          }
        }
      )
    end

    def await_final_phrase
      return unless @open && @audio_sent

      deadline = monotonic_now + FINAL_FLUSH_SECONDS
      sleep POLL_SECONDS while @pending_final.present? && monotonic_now < deadline

      if @pending_final.present?
        promoted = @pending_final
        @pending_final = nil
        checked = @guard.check_final(promoted)
        emit(type: SpeechConstants::Live::TYPE_FINAL, text: checked[:text]) if checked[:text].present?
      end
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def emit(event)
      @on_event.call(event)
    end

    def emit_error(message)
      emit(type: SpeechConstants::Live::TYPE_ERROR, error: message)
    end

    def provider_error_message
      MessageService::Speech.t(MessageService::Speech::PROVIDER_ERROR)
    end
  end
end
