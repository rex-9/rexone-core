# frozen_string_literal: true

# app/services/error_reporter_service.rb
#
# Centralized gateway around Rails.error.report that enforces severity: :error
# (Rails 8.1 defaults bare Rails.error.report to handled: true, severity: :warning,
# which RailsErrorDashboard::ErrorReporter silently drops), auto-derives a
# deterministic source label from caller_locations, and packs custom context keys
# into metadata so RED persists and displays them.
class ErrorReporterService
  LOG_PREFIX = "[ErrorReporter]".freeze

  LAYER_PREFIXES = %w[
    app/channels/
    app/controllers/concerns/
    app/controllers/
    app/jobs/
    app/mailers/
    app/models/concerns/
    app/models/
    app/serializers/
    app/services/
    config/initializers/
    lib/
  ].freeze

  NATIVE_RED_CONTEXT_KEYS = %i[
    user_id
    user
    current_user
    request
    request_url
    request_params
    job
    job_class
    jid
    queue
    retry_count
    service
    params
    additional_context
    metadata
    user_agent
    ip_address
    occurred_at
    app_version
    controller_name
    action_name
    request_id
    session_id
    http_method
  ].freeze

  class << self
    def report(error, context: {}, severity: :error, handled: true)
      exception = error.is_a?(Exception) ? error : StandardError.new(error.to_s)
      source = derive_source(caller_locations(1, 5))
      options = {
        handled: handled,
        severity: severity,
        context: normalize_context(context)
      }
      options[:source] = source if source.present?

      Rails.error.report(exception, **options)
      true
    rescue StandardError => reporting_error
      Rails.logger.error(
        "#{LOG_PREFIX} Failed to report #{error&.class}: #{error&.message} " \
        "(#{reporting_error.class}: #{reporting_error.message})"
      )
      false
    end

    private

    def derive_source(locations)
      location = Array(locations).find do |frame|
        !frame.path.to_s.end_with?("error_reporter_service.rb")
      end
      return nil unless location

      path = location.path.to_s
      root = Rails.root.to_s
      path = path.delete_prefix("#{root}/") if root.present? && path.start_with?("#{root}/")
      LAYER_PREFIXES.each do |prefix|
        if path.start_with?(prefix)
          path = path.delete_prefix(prefix)
          break
        end
      end

      normalized = path.sub(/\.rb\z/, "").tr("/", ".")
      method_label = location.base_label.to_s
      if method_label.present? && !method_label.start_with?("<")
        "#{normalized}##{method_label}"
      else
        normalized
      end
    end

    def normalize_context(raw_context)
      native = {}
      extra = {}

      if raw_context.is_a?(Hash)
        raw_context.each do |key, value|
          next if value.nil?

          sym_key = key.to_sym
          if NATIVE_RED_CONTEXT_KEYS.include?(sym_key)
            native[sym_key] = value
          else
            extra[sym_key] = value
          end
        end
      end

      if extra.any?
        existing_metadata = native[:metadata].is_a?(Hash) ? native[:metadata] : {}
        native[:metadata] = existing_metadata.merge(extra)
      end

      attach_current_user!(native)
      native
    end

    def attach_current_user!(native)
      return if native.key?(:user_id) || native.key?(:user) || native.key?(:current_user)

      current_user_id = current_actor_id
      native[:user_id] = current_user_id if current_user_id.present?
    end

    def current_actor_id
      return nil unless defined?(::Current)

      ::Current.user&.id
    rescue StandardError
      nil
    end
  end
end
