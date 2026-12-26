# frozen_string_literal: true

# app/services/locale_service.rb
#
# Single source of truth for application UI/AI/notification locales:
# - Supported language codes (`SUPPORTED`)
# - Header / parameter locale extraction (`.extract`)
# - Canonical locale resolution (`.normalize`) and LLM display names (`.language_name`)
class LocaleService
  SUPPORTED = %w[en my].freeze
  DEFAULT = "en".freeze
  LANGUAGE_NAMES = {
    "en" => "English",
    "my" => "Burmese (Myanmar language)"
  }.freeze

  class << self
    def extract(raw)
      return nil if raw.blank?

      code = raw.to_s.split(";").first.to_s.strip.downcase.split(/[-_,;\s]/).first
      code if SUPPORTED.include?(code)
    end

    def normalize(raw = nil)
      extract(raw) || extract(I18n.locale) || DEFAULT
    end

    def language_name(raw = nil)
      LANGUAGE_NAMES.fetch(normalize(raw), LANGUAGE_NAMES[DEFAULT])
    end
  end
end
