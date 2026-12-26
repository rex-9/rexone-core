# frozen_string_literal: true

require "bigdecimal"

module Ai
  class CostCalculator
    SECONDS_PER_MINUTE = BigDecimal("60")

    class << self
      def calculate(provider:, model:, prompt_tokens:, completion_tokens:, cached_tokens: 0, cache_creation_tokens: 0)
        rates = resolve_rates(provider: provider.to_s.downcase, model: model.to_s.downcase)

        prompt = [ prompt_tokens.to_i, 0 ].max
        completion = [ completion_tokens.to_i, 0 ].max
        cached = [ [ cached_tokens.to_i, 0 ].max, prompt ].min
        cache_creation = [ [ cache_creation_tokens.to_i, 0 ].max, prompt - cached ].min
        uncached_prompt = prompt - cached - cache_creation

        divisor = MoneyService.to_decimal(AiConstants::Pricing::PER_MILLION)
        precision = AiConstants::Pricing::DECIMAL_PRECISION

        input_rate = MoneyService.to_decimal(rates[:input])
        cached_rate = MoneyService.to_decimal(rates[:cached])
        cache_creation_rate = input_rate * MoneyService.to_decimal(AiConstants::Pricing::CACHE_CREATION_MULTIPLIER)
        output_rate = MoneyService.to_decimal(rates[:output])

        input_cost = (BigDecimal(uncached_prompt.to_s) * input_rate) / divisor
        cached_cost = (BigDecimal(cached.to_s) * cached_rate) / divisor
        cache_creation_cost = (BigDecimal(cache_creation.to_s) * cache_creation_rate) / divisor
        output_cost = (BigDecimal(completion.to_s) * output_rate) / divisor

        (input_cost + cached_cost + cache_creation_cost + output_cost)
          .round(precision, BigDecimal::ROUND_HALF_UP)
          .to_f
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

        seconds = MoneyService.to_decimal(audio_seconds)
        return 0.0 unless seconds.positive?

        rate_per_minute = resolve_audio_rate_per_minute(provider: provider.to_s.downcase, model: model.to_s.downcase)
        return 0.0 unless rate_per_minute.positive?

        ((seconds / SECONDS_PER_MINUTE) * rate_per_minute)
          .round(AiConstants::Pricing::DECIMAL_PRECISION, BigDecimal::ROUND_HALF_UP)
          .to_f
      end

      def calculate_tts(provider:, characters:)
        count = characters.to_i
        return 0.0 if count <= 0

        if provider.to_s.downcase == AiConstants::Provider::AZURE
          rate_per_million = MoneyService.to_decimal(
            SettingService.get(SettingConstants::Keys::SPEECH_AZURE_TTS_USD_PER_MILLION_CHARS)
          )
          return 0.0 unless rate_per_million.positive?

          return ((BigDecimal(count.to_s) * rate_per_million) / MoneyService.to_decimal(AiConstants::Pricing::PER_MILLION))
            .round(AiConstants::Pricing::DECIMAL_PRECISION, BigDecimal::ROUND_HALF_UP)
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
            input: MoneyService.to_decimal(record.input_cost_per_million),
            cached: MoneyService.to_decimal(record.cached_cost_per_million),
            output: MoneyService.to_decimal(record.output_cost_per_million)
          }
        end

        if Ai::Price.with_discarded.where(provider: provider, model: [ model, clean_model ]).where.not(discarded_at: nil).exists?
          return zero_rates
        end

        baseline = AiConstants::Pricing::BASELINE_RATES.dig(provider, clean_model)
        if baseline
          return {
            input: MoneyService.to_decimal(baseline[:input]),
            cached: MoneyService.to_decimal(baseline[:cached]),
            output: MoneyService.to_decimal(baseline[:output])
          }
        end

        zero_rates
      end

      def resolve_audio_rate_per_minute(provider:, model:)
        clean_model = model.sub(%r{^[^/]+/}, "")
        case provider
        when AiConstants::Provider::GEMINI
          live_model = SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_MODEL).to_s.downcase.sub(%r{\Amodels/}, "")
          live_rate = MoneyService.to_decimal(
            SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_AUDIO_USD_PER_MINUTE)
          )
          return live_rate if clean_model == live_model

          configured = AiConstants::Pricing::AUDIO_USD_PER_MINUTE[clean_model]
          configured.nil? ? live_rate : MoneyService.to_decimal(configured)
        when AiConstants::Provider::AZURE
          MoneyService.to_decimal(SettingService.get(SettingConstants::Keys::SPEECH_AZURE_STT_USD_PER_MINUTE))
        else
          BigDecimal("0")
        end
      end

      def zero_rates
        {
          input: BigDecimal("0"),
          cached: BigDecimal("0"),
          output: BigDecimal("0")
        }
      end
    end
  end
end
