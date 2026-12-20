# frozen_string_literal: true

require "bigdecimal"
require "bigdecimal/util"

module Ai
  class CostCalculator
    class << self
      def calculate(provider:, model:, prompt_tokens:, completion_tokens:, cached_tokens: 0, cache_creation_tokens: 0)
        rates = resolve_rates(provider: provider.to_s.downcase, model: model.to_s.downcase)

        prompt = [ prompt_tokens.to_i, 0 ].max
        completion = [ completion_tokens.to_i, 0 ].max
        cached = [ [ cached_tokens.to_i, 0 ].max, prompt ].min
        cache_creation = [ [ cache_creation_tokens.to_i, 0 ].max, prompt - cached ].min
        uncached_prompt = prompt - cached - cache_creation

        divisor = AiConstants::Pricing::PER_MILLION.to_d
        precision = AiConstants::Pricing::DECIMAL_PRECISION

        input_rate = rates[:input].to_d
        cached_rate = rates[:cached].to_d
        cache_creation_rate = input_rate * AiConstants::Pricing::CACHE_CREATION_MULTIPLIER.to_d
        output_rate = rates[:output].to_d

        input_cost = (uncached_prompt.to_d * input_rate) / divisor
        cached_cost = (cached.to_d * cached_rate) / divisor
        cache_creation_cost = (cache_creation.to_d * cache_creation_rate) / divisor
        output_cost = (completion.to_d * output_rate) / divisor

        (input_cost + cached_cost + cache_creation_cost + output_cost).round(precision).to_f
      end

      def calculate_transcription(provider:, model:, audio_seconds:, prompt_tokens: 0, completion_tokens: 0, cached_tokens: 0)
        if prompt_tokens.to_i.positive? || completion_tokens.to_i.positive?
          token_cost = calculate(
            provider: provider,
            model: model,
            prompt_tokens: prompt_tokens,
            completion_tokens: completion_tokens,
            cached_tokens: cached_tokens
          )
          return token_cost if token_cost.positive?
        end

        return 0.0 if audio_seconds.nil? || audio_seconds.to_f <= 0

        rate_per_minute = resolve_audio_rate_per_minute(provider: provider.to_s.downcase, model: model.to_s.downcase)
        return 0.0 unless rate_per_minute.positive?

        ((audio_seconds.to_d / 60) * rate_per_minute).round(AiConstants::Pricing::DECIMAL_PRECISION).to_f
      end

      def calculate_tts(provider:, characters:)
        count = characters.to_i
        return 0.0 if count <= 0

        if provider.to_s.downcase == "azure"
          rate_per_million = SettingService.get(SettingConstants::Keys::SPEECH_AZURE_TTS_USD_PER_MILLION_CHARS).to_d
          return ((count.to_d * rate_per_million) / AiConstants::Pricing::PER_MILLION.to_d)
            .round(AiConstants::Pricing::DECIMAL_PRECISION)
            .to_f
        end

        0.0
      end

      private

      def resolve_rates(provider:, model:)
        clean_model = model.sub(%r{^[^/]+/}, "")

        record = Ai::Price.kept.find_by(provider: provider, model: model) ||
                 Ai::Price.kept.find_by(provider: provider, model: clean_model) ||
                 Ai::Price.kept.find_by(model: clean_model)

        if record
          return {
            input: record.input_cost_per_million.to_d,
            cached: record.cached_cost_per_million.to_d,
            output: record.output_cost_per_million.to_d
          }
        end

        if Ai::Price.with_discarded.where(provider: provider, model: [ model, clean_model ]).where.not(discarded_at: nil).exists?
          return zero_rates
        end

        baseline = AiConstants::Pricing::BASELINE_RATES.dig(provider, clean_model)
        if baseline
          return {
            input: baseline[:input].to_d,
            cached: baseline[:cached].to_d,
            output: baseline[:output].to_d
          }
        end

        zero_rates
      end

      def resolve_audio_rate_per_minute(provider:, model:)
        clean_model = model.sub(%r{^[^/]+/}, "")
        case provider
        when AiConstants::Provider::GEMINI
          AiConstants::Pricing::AUDIO_USD_PER_MINUTE[clean_model] || SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_AUDIO_USD_PER_MINUTE).to_d
        when "azure"
          SettingService.get(SettingConstants::Keys::SPEECH_AZURE_STT_USD_PER_MINUTE).to_d
        else
          BigDecimal("0")
        end
      end

      def zero_rates
        {
          input: 0.0.to_d,
          cached: 0.0.to_d,
          output: 0.0.to_d
        }
      end
    end
  end
end
