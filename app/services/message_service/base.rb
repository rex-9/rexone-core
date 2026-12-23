# frozen_string_literal: true

module MessageService
  class Base
    LOOKUP_OPTION_KEYS = %i[locale scope default separator fallback].freeze

    class << self
      def translate(key, **options)
        return I18n.t(key, **options) if options.key?(:app_name)

        raw = I18n.t(key, **options.slice(*LOOKUP_OPTION_KEYS))
        return I18n.t(key, **options.merge(app_name: AppConfig::APP_NAME)) if needs_app_name?(raw)

        I18n.t(key, **options)
      end
      alias_method :t, :translate

      private

      def needs_app_name?(value)
        case value
        when String
          value.include?("%{app_name}")
        when Hash
          value.values.any? { |entry| needs_app_name?(entry) }
        else
          false
        end
      end
    end
  end
end
