module ApplicationCable
  class Channel < ActionCable::Channel::Base
    set_callback :unsubscribe, :around, :set_current_context
    rescue_from StandardError, with: :report_channel_error

    private

    def set_current_context
      Current.set(user: current_user) { yield }
    end

    def report_channel_error(exception)
      Rails.logger.error("[ActionCable] #{self.class.name} exception: #{exception.class}: #{exception.message}")
      Current.set(user: current_user) do
        ErrorReporterService.report(
          exception,
          context: { channel: self.class.name }
        )
      end
    end
  end
end
