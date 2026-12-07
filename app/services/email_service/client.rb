# app/services/email_service/client.rb

module EmailService
  class Client
    class << self
      delegate :send_email,
               :send_template,
               to: :provider

      private

      def provider
        provider_name = SettingService.get(SettingConstants::Keys::EMAIL_PROVIDER).to_s.downcase
        case provider_name.to_sym
        when :brevo
          Brevo.new
        when :one_signal
          OneSignal.new
        else
          raise Error, "Unknown email provider: #{provider_name}"
        end
      end
    end
  end
end
