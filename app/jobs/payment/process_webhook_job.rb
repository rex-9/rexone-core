# app/jobs/payment/process_webhook_job.rb

class Payment::ProcessWebhookJob < ApplicationJob
  STRIPE_LOG_PREFIX = Payment::Providers::Stripe::STRIPE_LOG_PREFIX

  queue_as :payments

  # Never process the same persisted Stripe event concurrently.
  limits_concurrency(
    to: 1,
    key: ->(webhook_event_id) { webhook_event_id },
    duration: 15.minutes
  )

  TRANSIENT_PROVIDER_ERRORS = [
    Stripe::APIConnectionError,
    Stripe::RateLimitError,
    Stripe::APIError,
    Payment::Providers::Error::Transient,
    Net::OpenTimeout,
    Net::ReadTimeout,
    Timeout::Error
  ].freeze

  TRANSIENT_DB_ERRORS = [
    ActiveRecord::Deadlocked,
    ActiveRecord::ConnectionTimeoutError
  ].freeze

  # Temporary Stripe/network failures should be retried automatically.
  retry_on(*TRANSIENT_PROVIDER_ERRORS, wait: :polynomially_longer, attempts: 10) do |job, error|
    job.send(:mark_retry_exhausted!, error)
  end

  # Temporary database contention should also be retried.
  retry_on(*TRANSIENT_DB_ERRORS, wait: :polynomially_longer, attempts: 5) do |job, error|
    job.send(:mark_retry_exhausted!, error)
  end

  def perform(webhook_event_id)
    webhook_event = Payment::WebhookEvent.find(webhook_event_id)

    # A retry or duplicate enqueue becomes a harmless no-op after the
    # event has already completed successfully.
    return if webhook_event.processed?

    webhook_event.with_lock do
      return if webhook_event.processed?

      webhook_event.start_processing!
    end

    Payment::Providers::Client.process_webhook(
      webhook_event.payload,
      provider: webhook_event.provider
    )

    webhook_event.mark_as_processed!
  rescue *TRANSIENT_PROVIDER_ERRORS, *TRANSIENT_DB_ERRORS
    raise
  rescue StandardError => error
    mark_webhook_as_failed(webhook_event, error)
    raise
  end

  private

  def mark_retry_exhausted!(error)
    ErrorReporterService.report(error)
    webhook_event = Payment::WebhookEvent.find_by(id: arguments.first)
    mark_webhook_as_failed(webhook_event, error)
  end

  def mark_webhook_as_failed(webhook_event, error)
    return unless webhook_event.present?
    return if webhook_event.processed?

    webhook_event.mark_as_failed!(error)

  rescue StandardError => tracking_error
    Rails.logger.error(
      "#{STRIPE_LOG_PREFIX} Could not mark webhook #{webhook_event.id} as failed: " \
      "#{tracking_error.class}: #{tracking_error.message}"
    )
  end
end
