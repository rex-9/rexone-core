# frozen_string_literal: true

module Ai
  module Providers
    class Gemini < Base
      def self.native_base_url
        url = SettingService.get(SettingConstants::Keys::AI_GEMINI_BASE_URL).to_s.strip.chomp("/")
        url = "https://generativelanguage.googleapis.com" if url.blank?
        url.sub(%r{/v1beta/openai\z|/openai\z}i, "")
      end

      protected

      def provider_name
        "Gemini"
      end

      def api_key
        AppConfig::GEMINI_API_KEY
      end

      def base_url
        url = SettingService.get(SettingConstants::Keys::AI_GEMINI_BASE_URL).to_s.strip.chomp("/")
        return "#{url}/v1beta/openai" if url == "https://generativelanguage.googleapis.com"

        url
      end

      def default_model
        SettingService.get(SettingConstants::Keys::AI_GEMINI_MODEL)
      end
    end
  end
end
