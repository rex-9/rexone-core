# app/controllers/v1/speech_controller.rb
class V1::SpeechController < V1::ApplicationController
  # POST /speech/tts
  def create_tts
    tts = tts_params
    if tts[:message_id].present?
      enqueue_message_tts(tts[:message_id])
    else
      synthesize_tts(tts)
    end
  end

  # POST /speech/stt
  def create_stt
    stt = stt_params
    audio = stt[:audio]
    audio_url = stt[:audio_url]
    language = stt[:language].presence

    if audio.present?
      result = SpeechService::Client.speech_to_text_from_file(audio: audio, language: language)
    elsif audio_url.present?
      result = SpeechService::Client.speech_to_text_from_url(audio_url: audio_url, language: language)
    else
      render_json_response(
        status_code: 422,
        message: speech_message(MessageService::Speech::AUDIO_REQUIRED),
        error: speech_message(MessageService::Speech::AUDIO_PARAMETER_MISSING)
      )
      return
    end

    route = SpeechService::Client.batch_transcribe_route
    Ai::RunService.record_direct_run!(
      user: current_user,
      feature: AiConstants::RunFeature::TRANSCRIBE,
      provider: route[:provider],
      model: result[:model].presence || route[:model],
      status: result[:error].present? ? AiConstants::RunStatus::FAILED : AiConstants::RunStatus::COMPLETED,
      output_chars: result[:text].to_s.length,
      usage: result[:usage],
      audio_seconds: result[:duration_seconds],
      error: result[:error],
      metadata: { endpoint: "speech_stt", language: language }.compact
    )

    if result[:error]
      ErrorReporterService.report(StandardError.new("STT failed: #{result[:error]}"))
      render_json_response(
        status_code: 500,
        message: speech_message(MessageService::Speech::SERVICE_ERROR),
        error: result[:error]
      )
    else
      render_json_response(
        status_code: 200,
        message: speech_message(MessageService::Speech::TRANSCRIBED),
        data: { text: result[:text] }
      )
    end
  end

  private

  def enqueue_message_tts(message_id)
    message = owned_chat_message(message_id)
    unless message
      render_json_response(
        status_code: 404,
        message: speech_message(MessageService::Speech::MESSAGE_NOT_FOUND),
        error: speech_message(MessageService::Speech::MESSAGE_NOT_FOUND)
      )
      return
    end

    result = SpeechService::Client.enqueue_message_tts(message)

    render_json_response(
      status_code: 200,
      message: speech_message(MessageService::Speech::TTS_QUEUED),
      data: {
        message_id: message.id,
        room_id: message.room_id,
        status: Chat::Message::STATUSES[:queued],
        job_id: result[:job_id]
      }
    )
  rescue SolidQueue::Job::EnqueueError, ActiveJob::EnqueueError => error
    ErrorReporterService.report(error)
    render_json_response(
      status_code: 503,
      message: speech_message(MessageService::Speech::QUEUE_FAILED),
      error: speech_message(MessageService::Speech::QUEUE_FAILED)
    )
  end

  def synthesize_tts(tts)
    text = tts[:text]

    if text.blank?
      render_json_response(
        status_code: 422,
        message: speech_message(MessageService::Speech::TEXT_REQUIRED),
        error: speech_message(MessageService::Speech::TEXT_PARAMETER_MISSING)
      )
      return
    end

    result = SpeechService::Client.text_to_speech(
      text: text,
      voice_name: tts[:voice_name].presence
    )

    if result[:error]
      ErrorReporterService.report(StandardError.new("TTS failed: #{result[:error]}"))
      render_json_response(
        status_code: 500,
        message: speech_message(MessageService::Speech::SERVICE_ERROR),
        error: result[:error]
      )
    else
      send_data result[:bytes],
        type: result[:content_type],
        filename: result[:filename],
        disposition: "inline"
    end
  end

  def owned_chat_message(message_id)
    Chat::Message
      .joins(:room)
      .merge(Chat::Room.for_user(current_user))
      .find_by(id: message_id)
  end

  def tts_params
    params.permit(:message_id, :text, :voice_name)
  end

  def stt_params
    params.permit(:audio, :audio_url, :language)
  end

  def speech_message(key, **options)
    MessageService::Speech.t(key, **options)
  end
end
