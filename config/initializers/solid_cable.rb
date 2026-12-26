# frozen_string_literal: true

# config/initializers/solid_cable.rb
#
# Hardens Solid Cable runtime behavior:
# 1. Recovers ActionCable::SubscriptionAdapter::SolidCable::Listener from
#    unexpected DB/connection errors instead of letting the polling thread die
#    silently while /up stays green.
# 2. Flushes SolidCable::BatchedBroadcaster on process exit so queued
#    broadcasts in waka/media are not dropped on graceful shutdown.

Rails.application.config.after_initialize do
  next if Rails.env.test?

  begin
    require "action_cable/subscription_adapter/solid_cable"
  rescue LoadError
    next
  end

  listener_class = ActionCable::SubscriptionAdapter::SolidCable::Listener

  unless listener_class.ancestors.any? { |mod| mod.name == "SolidCableListenerRecovery" }
    module ::SolidCableListenerRecovery
      MAX_BACKOFF_SECONDS = 10.0

      def listen
        recovery_attempt = 0

        loop do
          begin
            super
            break
          rescue ActionCable::SubscriptionAdapter::SolidCable::Listener::Stop
            break
          rescue StandardError => error
            recovery_attempt += 1
            delay = [ 0.5 * (2**[ recovery_attempt - 1, 5 ].min), MAX_BACKOFF_SECONDS ].min
            Rails.logger.error(
              "[SolidCable] Listener error (attempt #{recovery_attempt}): " \
              "#{error.class}: #{error.message} - retrying in #{delay}s"
            )
            ErrorReporterService.report(
              error,
              context: { attempt: recovery_attempt }
            )
            sleep(delay)
          end
        end
      end
    end

    listener_class.prepend(::SolidCableListenerRecovery)
  end

  at_exit do
    server = ActionCable.server
    next unless server.instance_variable_defined?(:@pubsub)

    pubsub = server.instance_variable_get(:@pubsub)
    pubsub&.shutdown
  rescue StandardError => error
    Rails.logger.warn("[SolidCable] Shutdown flush skipped: #{error.class}: #{error.message}")
  end
end
