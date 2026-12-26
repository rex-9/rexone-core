# frozen_string_literal: true

# app/channels/speech_live_channel.rb

require "base64"

class SpeechLiveChannel < ApplicationCable::Channel
  IDLE_CHECK_SECONDS = 5

  def subscribed
    unless current_user.can?(:create, "speech")
      reject
      return
    end

    stream_from stream_name
    @session_mutex = Mutex.new
    @started_at = Time.current
    @audio_bytes = 0
    @transcript_chars = 0
    @run_error = nil

    start_run
    start_live_session!
    watch_idle
  end

  def unsubscribed
    teardown
  end

  def audio(data)
    return if @teardown

    chunk = Base64.decode64(data["chunk"].to_s)
    return if chunk.empty?

    session = ensure_active_session!
    return if session.nil?

    @audio_bytes += chunk.bytesize
    session.write_audio(chunk)
  rescue ArgumentError
    nil
  end

  def audio_end
    return if @teardown

    session = @session_mutex&.synchronize { @session }
    return if session.nil? || (session.respond_to?(:stopped?) && session.stopped?)

    session.end_audio_stream if session.respond_to?(:end_audio_stream)
  end

  def stop
    teardown
  end

  def cancel
    teardown(immediate: true)
  end

  private

  def stream_name
    base = "#{SpeechConstants::Live::STREAM_PREFIX}_#{current_user.id}"
    session_id = sanitized_session_id
    session_id.present? ? "#{base}_#{session_id}" : base
  end

  def sanitized_session_id
    raw = params[:session_id].to_s.strip
    return nil if raw.blank? || raw.length > 64 || !raw.match?(/\A[A-Za-z0-9_-]+\z/)

    raw
  end

  def start_live_session!
    @session = SpeechService::Client.start_live_stt(
      language: params[:language],
      custom_vocabulary: SpeechService::MmiLanguage.vocabulary_for(current_user),
      on_event: ->(event) { push_event(event) }
    )
  end

  def ensure_active_session!
    @session_mutex.synchronize do
      return nil if @teardown

      if @session.nil? || (@session.respond_to?(:stopped?) && @session.stopped?)
        Rails.logger.info("[SpeechLiveChannel] Reviving live STT upstream session for user=#{current_user.id}")
        start_live_session!
      end
      @session
    end
  end

  def start_run
    route = SpeechService::Client.live_transcribe_route
    @run = Ai::RunService.start_transcribe(
      user: current_user,
      provider: route[:provider],
      model: route[:model],
      metadata: {
        endpoint: "speech_live",
        language: params[:language].presence
      }.compact
    )
  rescue => e
    Rails.logger.warn("[SpeechLiveChannel] run start failed: #{e.message}")
    ErrorReporterService.report(e)
    @run = nil
  end

  def push_event(event)
    case event[:type]
    when SpeechConstants::Live::TYPE_FINAL
      @transcript_chars += event[:text].to_s.length
    when SpeechConstants::Live::TYPE_ERROR
      @run_error ||= event[:error]
    end

    payload = event
    session_id = sanitized_session_id
    payload = event.merge(session_id: session_id) if session_id.present?

    SocketService::Client.broadcast_to_channel(
      channel: stream_name,
      message: payload[:text] || payload[:error] || "",
      data: payload
    )
  end

  def watch_idle
    @idle_thread = Thread.new do
      Current.set(user: current_user) do
        loop do
          sleep IDLE_CHECK_SECONDS
          break if @teardown

          pause_idle_session
        end
      rescue StandardError => e
        ErrorReporterService.report(e)
      end
    end
  end

  def pause_idle_session
    session_to_stop = nil
    @session_mutex.synchronize do
      return if @teardown || @session.nil?
      return unless @session.idle?

      session_to_stop = @session
      @session = nil
    end

    Rails.logger.info("[SpeechLiveChannel] Pausing idle live STT session for user=#{current_user.id}; awaiting next audio")
    session_to_stop&.stop
  end

  def teardown(immediate: false)
    return if @teardown

    @teardown = true
    session_to_stop = nil
    @session_mutex&.synchronize do
      session_to_stop = @session
      @session = nil
    end
    if immediate && session_to_stop.respond_to?(:cancel)
      session_to_stop.cancel
    else
      session_to_stop&.stop
    end
    finalize_run
    @idle_thread&.kill unless Thread.current == @idle_thread
  end

  def finalize_run
    return if @run.nil?

    audio_seconds = @audio_bytes.positive? ? (@audio_bytes.to_f / SpeechConstants::Live::AUDIO_BYTES_PER_SECOND) : nil
    status = @run_error.present? ? AiConstants::RunStatus::FAILED : AiConstants::RunStatus::COMPLETED
    Ai::RunService.finish_transcribe(
      @run,
      status: status,
      output_chars: @transcript_chars,
      audio_seconds: audio_seconds,
      latency_ms: @started_at ? ((Time.current - @started_at) * 1000).round : nil,
      error: @run_error
    )
  rescue => e
    Rails.logger.warn("[SpeechLiveChannel] run finalize failed: #{e.message}")
    ErrorReporterService.report(e)
  end
end
