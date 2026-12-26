# frozen_string_literal: true

# app/services/speech_service/mmi_language.rb
#
# Speech-specific MMI (Mixed-Multilingual Intelligence) helpers:
# - Bilingual live/batch STT BCP-47 language code pairs (e.g. my-MM + en-US)
# - Anti-romanization and script-fidelity language hints for STT
# - Core vocabulary biasing for product and technical terms
module SpeechService
  module MmiLanguage
    module_function

    def normalize_bcp47(language)
      raw = language.to_s.strip
      return nil if raw.empty?

      lower = raw.downcase
      return "my-MM" if lower == "my" || lower == "my-mm"
      return "en-US" if lower == "en" || lower == "en-us"

      raw
    end

    def default_for_locale(locale)
      LocaleService.normalize(locale) == "my" ? "my-MM" : "en-US"
    end

    def language_codes_for(language)
      normalized = normalize_bcp47(language)
      case normalized
      when "my-MM"
        %w[my-MM en-US]
      when nil, "en-US"
        %w[en-US my-MM]
      else
        [ normalized, "en-US" ].uniq
      end
    end

    def language_hint_sentence(language)
      normalized = normalize_bcp47(language)
      case normalized
      when "my-MM"
        "Primary audio language: Burmese (my-MM) with frequent English code-switching (en-US). Write Burmese words in standard Myanmar Unicode script (never Latin romanization) and keep spoken English or foreign technical terms verbatim in their original script."
      when "en-US"
        "Primary audio language: English (en-US), possibly mixed with Burmese (my-MM) or other terms. Transcribe English verbatim, any Burmese speech in standard Myanmar Unicode script (never Latin romanization), and never drift into unrelated scripts."
      when nil
        "Detect the spoken language(s) (typically Burmese my-MM, English en-US, or mixed code-switching). Write Burmese in standard Myanmar Unicode script (never Latin romanization), keep English or other foreign terms verbatim in their original script, and avoid phonetic drift."
      else
        "Primary audio language: #{normalized}, with possible English or multilingual code-switching. Preserve spoken languages in their native scripts without phonetic romanization or unrelated script drift."
      end
    end

    def vocabulary_for(_user = nil)
      SpeechConstants::Mmi::CORE_VOCABULARY.filter_map do |entry|
        clean = entry.to_s.strip
        clean if clean.present? && clean.length <= SpeechConstants::Mmi::VOCABULARY_MAX_LENGTH
      end.uniq(&:downcase).first(SpeechConstants::Mmi::VOCABULARY_LIMIT)
    end
  end
end
