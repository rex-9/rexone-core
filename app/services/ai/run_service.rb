# frozen_string_literal: true

# app/services/ai/run_service.rb
module Ai
  class RunService
    Error = Class.new(StandardError)
    MAX_TRANSIENT_FALLBACKS = 6
    MAX_DEPRECATION_RECOVERIES = 10
    MAX_FALLBACK_CANDIDATE_SKIPS = 5
    MODEL_INCOMPATIBLE_HTTP_STATUSES = [ 400, 403, 404, 410 ].freeze

    class << self
      def list(params = {})
        scope = Ai::Run.includes(:profile, :user, :chat_message)
        scope = scope.where(feature: params[:feature]) if params[:feature].present? && params[:feature] != AiConstants::Filter::ALL
        scope = scope.where(status: params[:status]) if params[:status].present? && params[:status] != AiConstants::Filter::ALL
        scope = scope.where(provider: params[:provider]) if params[:provider].present? && params[:provider] != AiConstants::Filter::ALL
        scope = scope.where(model: params[:model]) if params[:model].present? && params[:model] != AiConstants::Filter::ALL
        scope = scope.where(ai_profile_id: params[:profile_id]) if params[:profile_id].present?
        scope = scope.where(user_id: params[:user_id]) if params[:user_id].present?
        if params[:search].present?
          pattern = "%#{::ActiveRecord::Base.sanitize_sql_like(params[:search].to_s.strip)}%"
          scope = scope.left_joins(:profile).where(
            "ai_runs.model ILIKE :q OR ai_runs.feature ILIKE :q OR ai_runs.provider ILIKE :q OR ai_profiles.key ILIKE :q",
            q: pattern
          )
        end
        scope
      end

      def find(id)
        Ai::Run.includes(:profile, :user, :chat_message).find(id)
      end

      def execute_chat(user:, feature:, profile_key:, messages:, chat_message: nil, prompt_values: {}, metadata: {})
        profile = Ai::ProfileService.resolve!(profile_key)
        prepared_messages = with_system_prompt(profile, messages, prompt_values)
        llm_messages = Ai::ToonService.prepare_messages_for_llm(prepared_messages)
        run = create_run!(user, profile, feature, llm_messages, chat_message, metadata)
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        result = invoke_chat_with_recovery(
          profile: profile,
          run: run,
          messages: llm_messages,
          temperature: profile.temperature.to_f,
          max_tokens: profile.max_output_tokens,
          timeout_seconds: profile.timeout_seconds
        )

        latency_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
        choice = result.dig(AiConstants::ResponseKeys::CHOICES, 0) || {}
        message_obj = choice[AiConstants::ResponseKeys::MESSAGE] || {}
        output = message_obj[AiConstants::ResponseKeys::CONTENT].to_s

        if result[:error].present?
          fail_run!(run, result[:error], latency_ms, result)
        elsif output.blank?
          finish_reason = choice[AiConstants::ResponseKeys::FINISH_REASON]
          error_msg = if finish_reason == AiConstants::ResponseKeys::LENGTH
            "AI provider token limit exceeded during generation (finish_reason: length)"
          else
            ::MessageService::Ai.t(::MessageService::Ai::NO_RESPONSE)
          end
          fail_run!(run, error_msg, latency_ms, result)
          result[:error] = error_msg
        else
          converted_output = Ai::ToonService.toon_to_json(output)
          message_obj[AiConstants::ResponseKeys::CONTENT] = converted_output
          complete_run!(run, result, latency_ms)
        end
        result
      rescue StandardError => error
        latency_ms = started_at ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round : nil
        fail_run!(run, error.message, latency_ms) if run
        raise
      end

      def start_transcribe(user:, provider:, model:, metadata: {})
        return nil if user.nil?

        Ai::Run.create!(
          user: user,
          feature: AiConstants::RunFeature::TRANSCRIBE,
          provider: provider.to_s.downcase,
          model: model.to_s,
          status: AiConstants::RunStatus::PROCESSING,
          metadata: metadata
        )
      rescue StandardError => error
        Rails.logger.warn("[Ai::RunService] start_transcribe failed: #{error.message}")
        nil
      end

      def finish_transcribe(run, status:, output_chars: 0, usage: nil, audio_seconds: nil, latency_ms: nil, error: nil, model: nil)
        return nil if run.nil?

        resolved_model = model.presence || run.model
        normalized = extract_usage(usage)
        cost = if normalized[:prompt_tokens].positive? || normalized[:completion_tokens].positive?
          Ai::CostCalculator.calculate(
            provider: run.provider,
            model: resolved_model,
            prompt_tokens: normalized[:prompt_tokens],
            completion_tokens: normalized[:completion_tokens],
            cached_tokens: normalized[:cached_tokens],
            cache_creation_tokens: normalized[:cache_creation_tokens]
          )
        elsif audio_seconds.to_f.positive?
          Ai::CostCalculator.calculate_transcription(provider: run.provider, model: resolved_model, audio_seconds: audio_seconds.to_f)
        else
          0.0
        end

        run.metadata.cached_tokens = normalized[:cached_tokens] if normalized[:cached_tokens].positive?
        run.metadata.audio_seconds = audio_seconds.to_f.round(2) if audio_seconds.to_f.positive?
        run.update!(
          model: resolved_model,
          status: status,
          output_chars: output_chars.to_i,
          prompt_tokens: normalized[:prompt_tokens],
          completion_tokens: normalized[:completion_tokens],
          total_tokens: normalized[:total_tokens],
          cost: cost,
          latency_ms: latency_ms,
          error: error
        )
      rescue StandardError => update_error
        Rails.logger.warn("[Ai::RunService] finish_transcribe failed: #{update_error.message}")
        nil
      end

      def record_direct_run!(user:, feature:, provider:, model:, status:, input_chars: 0, output_chars: 0, usage: nil, audio_seconds: nil, latency_ms: nil, error: nil, metadata: {})
        return nil if user.nil?

        normalized_provider = provider.to_s.downcase
        normalized_model = model.to_s
        normalized = extract_usage(usage)
        cost = if feature == AiConstants::RunFeature::TTS
          Ai::CostCalculator.calculate_tts(provider: normalized_provider, characters: input_chars)
        elsif normalized[:prompt_tokens].positive? || normalized[:completion_tokens].positive?
          Ai::CostCalculator.calculate(
            provider: normalized_provider,
            model: normalized_model,
            prompt_tokens: normalized[:prompt_tokens],
            completion_tokens: normalized[:completion_tokens],
            cached_tokens: normalized[:cached_tokens],
            cache_creation_tokens: normalized[:cache_creation_tokens]
          )
        elsif audio_seconds.to_f.positive?
          Ai::CostCalculator.calculate_transcription(provider: normalized_provider, model: normalized_model, audio_seconds: audio_seconds.to_f)
        else
          0.0
        end

        run_meta = metadata.is_a?(Hash) ? metadata.dup : {}
        run_meta[:cached_tokens] = normalized[:cached_tokens] if normalized[:cached_tokens].positive?
        run_meta[:audio_seconds] = audio_seconds.to_f.round(2) if audio_seconds.to_f.positive?

        Ai::Run.create!(
          user: user,
          feature: feature,
          provider: normalized_provider,
          model: normalized_model,
          status: status,
          input_chars: input_chars.to_i,
          output_chars: output_chars.to_i,
          prompt_tokens: normalized[:prompt_tokens],
          completion_tokens: normalized[:completion_tokens],
          total_tokens: normalized[:total_tokens],
          cost: cost,
          latency_ms: latency_ms,
          error: error,
          metadata: run_meta
        )
      rescue StandardError => record_error
        Rails.logger.warn("[Ai::RunService] record_direct_run! failed: #{record_error.message}")
        nil
      end

      private

      def message_text_length(msg)
        content = msg[:content] || msg[AiConstants::ResponseKeys::CONTENT]
        return content.to_s.length unless content.is_a?(Array)

        content.sum do |part|
          if part.is_a?(Hash) && (part[:type] || part["type"]).to_s == "text"
            (part[:text] || part["text"]).to_s.length
          else
            0
          end
        end
      end

      def with_system_prompt(profile, messages, prompt_values)
        prompt = Ai::ProfileService.prompt_for(profile, **prompt_values)
        return messages if prompt.blank?
        return messages if messages.any? { |msg| msg[:role] == AiConstants::ChatRole::SYSTEM || msg[AiConstants::ResponseKeys::ROLE] == AiConstants::ChatRole::SYSTEM }

        [ { role: AiConstants::ChatRole::SYSTEM, content: prompt }, *messages ]
      end

      def create_run!(user, profile, feature, messages, chat_message, metadata)
        Ai::Run.create!(
          user: user,
          profile: profile,
          chat_message: chat_message,
          feature: feature,
          provider: profile.provider,
          model: profile.model,
          status: AiConstants::RunStatus::PROCESSING,
          input_messages_count: messages.size,
          input_chars: messages.sum { |msg| message_text_length(msg) },
          metadata: metadata
        )
      end

      def complete_run!(run, result, latency_ms)
        normalized = extract_usage(result[AiConstants::UsageKeys::USAGE])
        choice = result.dig(AiConstants::ResponseKeys::CHOICES, 0) || {}
        message_obj = choice[AiConstants::ResponseKeys::MESSAGE] || {}
        output = message_obj[AiConstants::ResponseKeys::CONTENT].to_s

        cost = Ai::CostCalculator.calculate(
          provider: run.provider,
          model: run.model,
          prompt_tokens: normalized[:prompt_tokens],
          completion_tokens: normalized[:completion_tokens],
          cached_tokens: normalized[:cached_tokens],
          cache_creation_tokens: normalized[:cache_creation_tokens]
        )

        run.metadata.cached_tokens = normalized[:cached_tokens] if normalized[:cached_tokens].positive?
        if result.is_a?(Hash)
          run.metadata.http_status = result[:http_status] if result[:http_status].present?
          run.metadata.provider_error = result[:raw_error].to_s.truncate(1_000) if result[:raw_error].present?
        end
        run.update!(
          status: AiConstants::RunStatus::COMPLETED,
          output_chars: output.length,
          prompt_tokens: normalized[:prompt_tokens],
          completion_tokens: normalized[:completion_tokens],
          total_tokens: normalized[:total_tokens],
          cost: cost,
          latency_ms: latency_ms,
          error: nil
        )
      end

      def fail_run!(run, error, latency_ms, result = nil)
        normalized = extract_usage(result ? result[AiConstants::UsageKeys::USAGE] : nil)

        cost = if normalized[:prompt_tokens].positive? || normalized[:completion_tokens].positive?
          Ai::CostCalculator.calculate(
            provider: run.provider,
            model: run.model,
            prompt_tokens: normalized[:prompt_tokens],
            completion_tokens: normalized[:completion_tokens],
            cached_tokens: normalized[:cached_tokens],
            cache_creation_tokens: normalized[:cache_creation_tokens]
          )
        else
          0.0
        end

        run.metadata.cached_tokens = normalized[:cached_tokens] if normalized[:cached_tokens].positive?
        if result.is_a?(Hash)
          run.metadata.http_status = result[:http_status] if result[:http_status].present?
          run.metadata.provider_error = result[:raw_error].to_s.truncate(1_000) if result[:raw_error].present?
        end
        run.update!(
          status: AiConstants::RunStatus::FAILED,
          output_chars: 0,
          prompt_tokens: normalized[:prompt_tokens],
          completion_tokens: normalized[:completion_tokens],
          total_tokens: normalized[:total_tokens],
          cost: cost,
          latency_ms: latency_ms,
          error: error
        )
      end

      def invoke_chat_with_recovery(profile:, run:, messages:, temperature:, max_tokens:, timeout_seconds:)
        active_model = profile.model

        if Ai::ModelDeprecationService.deprecated?(profile.provider, active_model) || !AiConstants::Provider.chat_model?(active_model)
          reason = Ai::ModelDeprecationService.deprecated?(profile.provider, active_model) ? "is marked deprecated" : "is not a general chat model"
          replacement = Ai::ModelDeprecationService.recover!(
            profile: profile,
            failed_model: active_model,
            raw_error: "Configured model '#{active_model}' #{reason}"
          )
          if replacement.present? && replacement != active_model
            active_model = replacement
            run.update!(model: replacement)
          end
        end

        primary_model = active_model
        tried_models = [ active_model ]
        transient_queue = nil
        transient_fallbacks_used = 0
        deprecation_recoveries = 0
        fallback_skips = 0

        if Ai::ModelDeprecationService.in_quota_cooldown?(profile.provider, active_model)
          transient_queue = Ai::ModelDeprecationService.fallback_candidates(
            provider: profile.provider,
            current_model: primary_model
          )
          healthy_candidate = transient_queue.find do |model|
            !Ai::ModelDeprecationService.in_quota_cooldown?(profile.provider, model) &&
              !tried_models.include?(model)
          end
          if healthy_candidate.present?
            transient_queue.delete(healthy_candidate)
            Rails.logger.warn(
              "[Ai::RunService] Model #{profile.provider}/#{active_model} is in quota cooldown; " \
              "skipping directly to #{healthy_candidate}"
            )
            tried_models << healthy_candidate
            active_model = healthy_candidate
            run.update!(model: active_model)
          end
        end

        loop do
          result = Ai::Providers::Client.chat(
            provider: profile.provider,
            messages: messages,
            model: active_model,
            temperature: temperature,
            max_tokens: max_tokens,
            timeout_seconds: timeout_seconds
          )

          if result[:quota_exceeded] || result[:http_status] == 429
            Ai::ModelDeprecationService.mark_quota_cooldown!(
              provider: profile.provider,
              model: active_model
            )
          end

          run.metadata.tried_models = tried_models.uniq
          incompatible_fallback = active_model != primary_model &&
            (result[:deprecated_model] || MODEL_INCOMPATIBLE_HTTP_STATUSES.include?(result[:http_status]))

          if result[:deprecated_model] && active_model == primary_model
            return result if deprecation_recoveries >= MAX_DEPRECATION_RECOVERIES

            deprecation_recoveries += 1
            replacement = Ai::ModelDeprecationService.recover!(
              profile: profile,
              failed_model: active_model,
              raw_error: result[:raw_error]
            )
            return result if replacement.blank? || tried_models.include?(replacement)

            primary_model = active_model = replacement
            tried_models << replacement
            run.metadata.tried_models = tried_models.uniq
            transient_queue = nil
            transient_fallbacks_used = 0
            fallback_skips = 0
            run.update!(model: replacement)
          elsif incompatible_fallback && fallback_skips < MAX_FALLBACK_CANDIDATE_SKIPS
            Ai::ModelDeprecationService.mark_deprecated!(provider: profile.provider, model: active_model) if result[:deprecated_model]
            fallback_skips += 1
            next_candidate = shift_untried_fallback(transient_queue, profile.provider, tried_models)
            return result if next_candidate.blank?

            tried_models << next_candidate
            run.metadata.tried_models = tried_models.uniq
            active_model = next_candidate
            run.update!(model: active_model)
          elsif result[:transient_error] && transient_fallbacks_used < MAX_TRANSIENT_FALLBACKS
            transient_queue ||= Ai::ModelDeprecationService.fallback_candidates(
              provider: profile.provider,
              current_model: primary_model
            )
            fallback_model = shift_untried_fallback(transient_queue, profile.provider, tried_models)
            return result if fallback_model.blank?

            transient_fallbacks_used += 1
            tried_models << fallback_model
            run.metadata.tried_models = tried_models.uniq
            Rails.logger.warn(
              "[Ai::RunService] Transient error on #{profile.provider}/#{active_model} " \
              "(#{result[:http_status] || result[:raw_error]}); retrying with fallback model #{fallback_model} " \
              "(#{transient_fallbacks_used}/#{MAX_TRANSIENT_FALLBACKS})"
            )
            active_model = fallback_model
            run.update!(model: fallback_model)
          else
            return result
          end
        end
      end

      def shift_untried_fallback(queue, provider, tried_models)
        return nil if queue.nil?

        while (candidate = queue.shift)
          next if tried_models.include?(candidate)
          next if Ai::ModelDeprecationService.deprecated?(provider, candidate)

          return candidate
        end

        nil
      end

      def extract_usage(usage)
        empty = { prompt_tokens: 0, completion_tokens: 0, cached_tokens: 0, cache_creation_tokens: 0, total_tokens: 0 }
        return empty unless usage.is_a?(Hash)

        # Native Gemini usageMetadata format (camelCase).
        if usage.key?(AiConstants::UsageKeys::PROMPT_TOKEN_COUNT) || usage.key?(AiConstants::UsageKeys::CANDIDATES_TOKEN_COUNT)
          prompt = usage[AiConstants::UsageKeys::PROMPT_TOKEN_COUNT].to_i
          candidates = usage[AiConstants::UsageKeys::CANDIDATES_TOKEN_COUNT].to_i
          thoughts = usage[AiConstants::UsageKeys::THOUGHTS_TOKEN_COUNT].to_i
          completion = candidates + thoughts
          cached = usage[AiConstants::UsageKeys::CACHED_CONTENT_TOKEN_COUNT_CAMEL].to_i
          total = usage[AiConstants::UsageKeys::TOTAL_TOKEN_COUNT].to_i
          total = prompt + completion if total <= 0
          return { prompt_tokens: prompt, completion_tokens: completion, cached_tokens: cached, cache_creation_tokens: 0, total_tokens: total }
        end

        # Native Anthropic usage format: input_tokens excludes cache read and cache creation tokens.
        if usage.key?(AiConstants::UsageKeys::INPUT_TOKENS) && !usage.key?(AiConstants::UsageKeys::PROMPT_TOKENS)
          cache_read = usage[AiConstants::UsageKeys::CACHE_READ_INPUT_TOKENS].to_i
          cache_creation = usage[AiConstants::UsageKeys::CACHE_CREATION_INPUT_TOKENS].to_i
          prompt = usage[AiConstants::UsageKeys::INPUT_TOKENS].to_i + cache_read + cache_creation
          completion = usage[AiConstants::UsageKeys::OUTPUT_TOKENS].to_i
          return {
            prompt_tokens: prompt,
            completion_tokens: completion,
            cached_tokens: cache_read,
            cache_creation_tokens: cache_creation,
            total_tokens: prompt + completion
          }
        end

        # OpenAI-compatible format (OpenAI, DeepSeek, Gemini OpenAI-compat).
        prompt = usage[AiConstants::UsageKeys::PROMPT_TOKENS].to_i
        completion = usage[AiConstants::UsageKeys::COMPLETION_TOKENS].to_i
        cached = extract_cached_tokens(usage).to_i
        cache_creation = usage[AiConstants::UsageKeys::CACHE_CREATION_INPUT_TOKENS].to_i
        reasoning = usage.dig(AiConstants::UsageKeys::COMPLETION_TOKENS_DETAILS, AiConstants::UsageKeys::REASONING_TOKENS).to_i
        reported_total = usage[AiConstants::UsageKeys::TOTAL_TOKENS].to_i

        # Only add reasoning_tokens if total_tokens confirms they were excluded from completion_tokens.
        if reasoning.positive? && reported_total == (prompt + completion + reasoning)
          completion += reasoning
        end

        total = reported_total.positive? ? reported_total : (prompt + completion)
        {
          prompt_tokens: prompt,
          completion_tokens: completion,
          cached_tokens: cached,
          cache_creation_tokens: cache_creation,
          total_tokens: total
        }
      end

      def extract_cached_tokens(usage)
        return 0 unless usage.is_a?(Hash)

        usage.dig(AiConstants::UsageKeys::PROMPT_TOKENS_DETAILS, AiConstants::UsageKeys::CACHED_TOKENS) ||
          usage[AiConstants::UsageKeys::PROMPT_CACHE_HIT_TOKENS] ||
          usage[AiConstants::UsageKeys::CACHE_READ_INPUT_TOKENS] ||
          usage.dig(AiConstants::UsageKeys::USAGE_METADATA, AiConstants::UsageKeys::CACHED_CONTENT_TOKEN_COUNT) ||
          usage[AiConstants::UsageKeys::CACHED_CONTENT_TOKEN_COUNT_CAMEL] ||
          usage[AiConstants::UsageKeys::CACHED_TOKENS] ||
          0
      end
    end
  end
end
