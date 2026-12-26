# frozen_string_literal: true

# app/controllers/webhooks/google_play_controller.rb
class Webhooks::GooglePlayController < ActionController::API
  LOG_PREFIX = Payment::Providers::GooglePlay::LOG_PREFIX

  def create
    raw_payload = request.raw_post
    authorization = request.headers[AuthConstants::Headers::AUTHORIZATION]

    verified_event = Payment::Providers::Client.verify_webhook(
      raw_payload,
      authorization,
      provider: PaymentConstants::Provider::GOOGLE_PLAY
    )

    unless Payment::Providers::Client.supported_webhook_event?(
      verified_event[:event_type],
      provider: PaymentConstants::Provider::GOOGLE_PLAY
    )
      Rails.logger.info(
        "#{LOG_PREFIX} Ignored unsupported webhook event: #{verified_event[:event_type]}"
      )

      render json: {
        received: true,
        event_id: verified_event[:event_id],
        status: "ignored"
      }, status: :ok

      return
    end

    webhook_event = persist_webhook_event!(verified_event)
    if webhook_event.processed?
      render json: {
        received: true,
        event_id: webhook_event.provider_event_id,
        status: "already_processed"
      }, status: :ok

      return
    end

    job = Payment::ProcessWebhookJob.perform_later(webhook_event.id)

    Rails.logger.info(
      "#{LOG_PREFIX} Webhook queued: " \
      "event_id=#{webhook_event.provider_event_id} " \
      "event_type=#{webhook_event.event_type} " \
      "job_id=#{job.job_id}"
    )

    render json: {
      received: true,
      event_id: webhook_event.provider_event_id,
      status: NotificationConstants::OperationStatus::QUEUED,
      operation_id: "#{NotificationConstants::OperationType::PAYMENT_WEBHOOK}:#{webhook_event.id}",
      operation_type: NotificationConstants::OperationType::PAYMENT_WEBHOOK,
      job_id: job.job_id
    }, status: :ok
  rescue Payment::Providers::Error::Signature => error
    Rails.logger.warn("#{LOG_PREFIX} Invalid webhook signature: #{error.message}")
    ErrorReporterService.report(error)
    render json: {
      received: false,
      error: payment_message(MessageService::Payment::INVALID_GOOGLE_PLAY_SIGNATURE)
    }, status: :bad_request
  rescue JSON::ParserError => error
    Rails.logger.warn("#{LOG_PREFIX} Invalid webhook payload: #{error.message}")
    ErrorReporterService.report(error)
    render json: {
      received: false,
      error: payment_message(MessageService::Payment::INVALID_JSON_PAYLOAD)
    }, status: :bad_request
  rescue SolidQueue::Job::EnqueueError => error
    ErrorReporterService.report(error)
    Rails.logger.error("#{LOG_PREFIX} Failed to enqueue webhook: #{error.message}")
    render json: {
      received: false,
      error: payment_message(MessageService::Payment::WEBHOOK_QUEUE_FAILED)
    }, status: :service_unavailable
  rescue ActiveRecord::ActiveRecordError => error
    ErrorReporterService.report(error)
    Rails.logger.error("#{LOG_PREFIX} Failed to persist webhook: #{error.message}")
    render json: {
      received: false,
      error: payment_message(MessageService::Payment::WEBHOOK_PERSIST_FAILED)
    }, status: :internal_server_error
  rescue StandardError => error
    ErrorReporterService.report(error)
    Rails.logger.error("#{LOG_PREFIX} Unexpected webhook error: #{error.class}: #{error.message}")
    render json: {
      received: false,
      error: payment_message(MessageService::Payment::WEBHOOK_PROCESSING_FAILED)
    }, status: :internal_server_error
  end

  private

  def payment_message(key, **options)
    MessageService::Payment.t(key, **options)
  end

  def persist_webhook_event!(verified_event)
    Payment::WebhookEvent.find_or_create_by!(
      provider: PaymentConstants::Provider::GOOGLE_PLAY,
      provider_event_id: verified_event[:event_id]
    ) do |webhook_event|
      webhook_event.event_type = verified_event[:event_type]
      webhook_event.livemode = verified_event[:livemode] || false
      webhook_event.payload = verified_event[:payload]
      webhook_event.received_at = Time.current
    end
  rescue ActiveRecord::RecordNotUnique
    Payment::WebhookEvent.find_by!(
      provider: PaymentConstants::Provider::GOOGLE_PLAY,
      provider_event_id: verified_event[:event_id]
    )
  end
end
