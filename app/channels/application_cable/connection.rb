# app/channels/application_cable/connection.rb

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    rescue_from StandardError, with: :report_connection_error
    around_command :set_current_context

    def connect
      self.current_user = authenticate!
    end

    def on_error(message)
      Current.set(user: current_user) do
        ErrorReporterService.report(
          StandardError.new("ActionCable connection error: #{message}"),
          context: { path: request&.path }
        )
      end
      super
    end

    private

    def set_current_context
      Current.set(user: current_user) { yield }
    end

    def authenticate!
      token = request.params[:token]
      unless token.present?
        Rails.logger.warn("[ActionCable] Unauthorized connection: missing token (path=#{request&.path})")
        reject_unauthorized_connection
      end

      payload = Warden::JWTAuth::TokenDecoder.new.call(token)

      User.find(payload["sub"])
    rescue JWT::DecodeError,
           JWT::ExpiredSignature,
           ActiveRecord::RecordNotFound => error
      Rails.logger.warn("[ActionCable] Unauthorized connection: #{error.class} (path=#{request&.path})")
      reject_unauthorized_connection
    rescue StandardError => error
      ErrorReporterService.report(
        error,
        context: { path: request&.path }
      )
      reject_unauthorized_connection
    end

    def report_connection_error(exception)
      Rails.logger.error("[ActionCable] Connection exception: #{exception.class}: #{exception.message}")
      Current.set(user: current_user) do
        ErrorReporterService.report(
          exception,
          context: { path: request&.path }
        )
      end
    end
  end
end
