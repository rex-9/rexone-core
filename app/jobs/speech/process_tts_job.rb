class Speech::ProcessTtsJob < ApplicationJob
  LOG_PREFIX = "[SpeechTTS]".freeze

  queue_as :ai
  queue_with_priority(-10)

  limits_concurrency(
    to: 1,
    key: ->(message_id) { "tts:#{message_id}" },
    duration: 30.minutes
  )

  retry_on SpeechService::Error,
           StorageService::Error,
           wait: :polynomially_longer,
           attempts: 5 do |job, error|
    ErrorReporterService.report(
      error,
      context: { message_id: job.arguments.first }
    )
    job.send(:mark_as_failed!, job.arguments.first, error)
  end

  discard_on ActiveRecord::RecordNotFound

  def perform(message_id)
    message = Chat::Message.find(message_id)
    return if message.metadata.tts_status == Chat::Message::STATUSES[:completed]

    update_tts!(message, Chat::Message::STATUSES[:processing])

    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = SpeechService::Client.text_to_speech(text: message.content)
    latency_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    raise SpeechService::Error, result[:error] if result[:error].present?

    voice = SettingService.get(SettingConstants::Keys::SPEECH_AZURE_VOICE).to_s.presence || SpeechConstants::Tts::AZURE_FALLBACK_MODEL
    Ai::RunService.record_direct_run!(
      user: message.room.user,
      feature: AiConstants::RunFeature::TTS,
      provider: AiConstants::Provider::AZURE,
      model: voice,
      status: AiConstants::RunStatus::COMPLETED,
      input_chars: SpeechService::Client.sanitize_for_speech(message.content).length,
      latency_ms: latency_ms,
      metadata: {
        AiConstants::RequestMetadata::ROOM_ID => message.room_id,
        AiConstants::RequestMetadata::FLOW => AiConstants::RunFlow::SPEECH_TTS
      }
    )

    upload = upload_audio!(message, result)
    asset = persist_asset!(message, upload)
    enqueue_media_processing(asset)
    update_tts!(message, Chat::Message::STATUSES[:completed], tts_error: nil)
    notify_completed(message)
  rescue SpeechService::Error, StorageService::Error => error
    update_tts!(message, Chat::Message::STATUSES[:processing], tts_error: error.message) if message
    raise
  rescue StandardError => error
    mark_as_failed!(message_id, error)
    raise
  end

  private

  def upload_audio!(message, result)
    storage_key = AssetConstants::AssetName.tts_for_message(
      message.id,
      user_id: message.room.user_id
    )

    Tempfile.create([ "tts-#{message.id}", ".mp3" ]) do |file|
      file.binmode
      file.write(result[:bytes])
      file.rewind

      StorageService::Client.upload(
        file.path,
        storage_key: storage_key,
        resource_type: AssetConstants::AssetFormat.storage_resource_type(MediaConstants::AUDIO_EXT_MP3),
        overwrite: true
      )
    end
  end

  def persist_asset!(message, upload)
    asset = message.tts_asset
    asset.assign_attributes(
      name: upload[:storage_key],
      url: upload[:url],
      type: AssetConstants::AssetType::TTS,
      format: AssetConstants::AssetFormat::AUDIO,
      size_bytes: upload[:bytes],
      source: AssetConstants::AssetSource::UPLOAD,
      storage_key: upload[:storage_key],
      extension: upload[:format].presence || "mp3",
      status: media_processing_enabled? ? MediaConstants::Status::PENDING : MediaConstants::Status::READY,
      assetable: message
    )
    asset.save!
    asset.clear_compression_count!
    asset
  end

  def enqueue_media_processing(asset)
    return unless asset.pending?

    Media::CompressMediaJob.perform_later(asset_id: asset.id)
  end

  def media_processing_enabled?
    MediaConstants::MEDIA_CONTAINER_ENABLED
  end

  def notify_completed(message)
    copy = speech_message(MessageService::Speech::TTS_READY)
    NotificationService::Center.notify(
      user_id: message.room.user_id,
      title: copy,
      message: copy,
      data: {
        type: NotificationConstants::NotificationType::TTS_READY,
        room_id: message.room_id,
        message_id: message.id,
        assets: serialized_assets(message)
      },
      send_push: false,
      send_socket: true,
      send_email: false
    )
  end

  def mark_as_failed!(message_id, error)
    message = Chat::Message.find_by(id: message_id)
    return unless message
    return if message.metadata.tts_status == Chat::Message::STATUSES[:completed]

    update_tts!(message, Chat::Message::STATUSES[:failed], tts_error: error.message)

    copy = speech_message(MessageService::Speech::TTS_FAILED)
    NotificationService::Center.notify(
      user_id: message.room.user_id,
      title: copy,
      message: copy,
      data: {
        type: NotificationConstants::NotificationType::TTS_FAILED,
        room_id: message.room_id,
        message_id: message.id,
        assets: []
      },
      send_push: false,
      send_socket: true,
      send_email: false
    )

    Rails.logger.error(
      "#{LOG_PREFIX} TTS failed: message_id=#{message_id} #{error.class}: #{error.message}"
    )
  rescue StandardError => tracking_error
    ErrorReporterService.report(
      tracking_error,
      context: { message_id: message_id }
    )
    Rails.logger.error(
      "#{LOG_PREFIX} Could not record TTS failure for #{message_id}: " \
      "#{tracking_error.class}: #{tracking_error.message}"
    )
  end

  def update_tts!(message, status, tts_error: :unchanged)
    message.metadata.tts_status = status
    message.metadata.tts_error = tts_error unless tts_error == :unchanged
    message.save!
  end

  def serialized_assets(message)
    AssetSerializer.collection_attributes(message.assets.reload)
  end

  def speech_message(key)
    MessageService::Speech.t(key)
  end
end
