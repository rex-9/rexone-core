# frozen_string_literal: true

require "net/http"
require "json"
require "bigdecimal"
require "bigdecimal/util"

module Ai
  # Synchronizes tracked model pricing from the configured LiteLLM registry URL
  # and produces a transparent report of every change and active profile audit.
  class PriceSyncService
    IGNORED_MODES = %w[decisions image_generation embedding rerank moderation responses completion].freeze
    SPEECH_MODES = %w[audio_transcription realtime audio_speech].freeze
    SPEECH_MODEL_PATTERN = /(?:^|[-_.])(?:transcribe|live|tts|stt|whisper|speech|audio|realtime)(?:$|[-_.])/i

    class << self
      def sync!
        sync_with_report![:synced_count]
      end

      # Inserts missing verified baseline rates without overwriting synced or admin-edited rows.
      def seed_baseline_prices!
        created = 0
        AiConstants::Pricing::BASELINE_RATES.each do |provider, models|
          models.each do |model, rates|
            next if Ai::Price.with_discarded.exists?(provider: provider, model: model)

            Ai::Price.create!(
              provider: provider,
              model: model,
              currency: AiConstants::Pricing::DEFAULT_CURRENCY,
              input_cost_per_million: rates[:input],
              cached_cost_per_million: rates[:cached],
              output_cost_per_million: rates[:output]
            )
            created += 1
          end
        end
        created
      end

      def sync_with_report!
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        registry_url = AiConstants::Pricing.registry_url
        tracked_providers = AiConstants::Provider::ALL

        fetch_result = fetch_pricing_payload(registry_url)
        if fetch_result[:error].present? || !fetch_result[:payload].is_a?(Hash) || fetch_result[:payload].blank?
          return build_failure_report(
            registry_url: registry_url,
            tracked_providers: tracked_providers,
            http_status: fetch_result[:http_status],
            error: fetch_result[:error].presence || "Empty pricing registry payload",
            started_at: started_at
          )
        end

        counts = sync_from_payload(fetch_result[:payload], tracked_providers)
        {
          success: true,
          registry_url: registry_url,
          http_status: fetch_result[:http_status],
          error: nil,
          tracked_providers: tracked_providers,
          upstream_entries: fetch_result[:payload].size,
          synced_count: counts[:synced_count],
          created_count: counts[:created_count],
          updated_count: counts[:updated_count],
          unchanged_count: counts[:unchanged_count],
          restored_count: counts[:restored_count],
          skipped_count: counts[:skipped_count],
          by_provider: counts[:by_provider],
          active_profiles: active_profile_snapshot,
          duration_ms: elapsed_ms(started_at)
        }
      rescue StandardError => e
        Rails.logger.warn("[Ai::PriceSyncService] Remote sync failed: #{e.message}")
        build_failure_report(
          registry_url: AiConstants::Pricing.registry_url,
          tracked_providers: AiConstants::Provider::ALL,
          http_status: nil,
          error: "#{e.class}: #{e.message}",
          started_at: started_at
        )
      end

      private

      def fetch_pricing_payload(registry_url)
        uri = URI(registry_url)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.open_timeout = AiConstants::Pricing::SYNC_OPEN_TIMEOUT
        http.read_timeout = AiConstants::Pricing::SYNC_READ_TIMEOUT

        response = http.get(uri.request_uri)
        status = response.code.to_i
        unless response.is_a?(Net::HTTPSuccess)
          return { payload: nil, http_status: status, error: "HTTP #{response.code} (#{response.message})" }
        end

        { payload: JSON.parse(response.body), http_status: status, error: nil }
      rescue StandardError => e
        { payload: nil, http_status: nil, error: "#{e.class}: #{e.message}" }
      end

      def sync_from_payload(data, tracked_providers)
        by_provider = tracked_providers.each_with_object({}) do |provider, acc|
          acc[provider] = { total: 0, created: 0, updated: 0, unchanged: 0, restored: 0 }
        end

        created = 0
        updated = 0
        unchanged = 0
        restored = 0
        skipped = 0

        divisor = AiConstants::Pricing::PER_MILLION.to_d
        precision = AiConstants::Pricing::DECIMAL_PRECISION
        selected_entries = {}

        data.each do |model_key, info|
          next unless info.is_a?(Hash)

          provider = (info[AiConstants::Pricing::RegistryKeys::PROVIDER] || "").downcase
          next unless tracked_providers.include?(provider)

          raw_input = info[AiConstants::Pricing::RegistryKeys::INPUT_COST]
          input_cost = (raw_input.to_d * divisor).round(precision)
          if input_cost.zero? && info[AiConstants::Pricing::RegistryKeys::AUDIO_INPUT_COST].present?
            input_cost = (info[AiConstants::Pricing::RegistryKeys::AUDIO_INPUT_COST].to_d * divisor).round(precision)
          end

          has_explicit_cached = !info[AiConstants::Pricing::RegistryKeys::CACHED_INPUT_COST].nil?
          cached_cost =
            if has_explicit_cached
              (info[AiConstants::Pricing::RegistryKeys::CACHED_INPUT_COST].to_d * divisor).round(precision)
            else
              (input_cost * AiConstants::Pricing::DEFAULT_CACHE_DISCOUNT_RATIO.to_d).round(precision)
            end
          output_cost = (info[AiConstants::Pricing::RegistryKeys::OUTPUT_COST].to_d * divisor).round(precision)

          if input_cost.zero? && output_cost.zero?
            skipped += 1
            next
          end

          clean_model = model_key.sub(%r{^[^/]+/}, "")
          mode = info["mode"].to_s.downcase
          if IGNORED_MODES.include?(mode)
            skipped += 1
            next
          end

          is_speech_model = SPEECH_MODES.include?(mode) || clean_model.match?(SPEECH_MODEL_PATTERN)
          unless is_speech_model || AiConstants::Provider.chat_model?(clean_model)
            skipped += 1
            next
          end

          if Ai::ModelDeprecationService.deprecated?(provider, clean_model)
            skipped += 1
            next
          end

          canonical_key = "#{provider}/#{clean_model}"
          candidate = {
            provider: provider,
            model: clean_model,
            input_cost: input_cost,
            cached_cost: cached_cost,
            output_cost: output_cost,
            has_explicit_cached: has_explicit_cached,
            is_canonical_key: model_key == canonical_key
          }

          pair = [ provider, clean_model ]
          existing = selected_entries[pair]
          if existing.nil? || better_registry_entry?(candidate, existing)
            selected_entries[pair] = candidate
          end
        end

        selected_entries.each_value do |entry|
          price = Ai::Price.with_discarded.find_or_initialize_by(provider: entry[:provider], model: entry[:model])
          was_new = price.new_record?
          was_discarded = price.discarded?

          price.input_cost_per_million = entry[:input_cost]
          price.cached_cost_per_million = entry[:cached_cost]
          price.output_cost_per_million = entry[:output_cost]
          price.currency = AiConstants::Pricing::DEFAULT_CURRENCY

          stats = by_provider[entry[:provider]]
          stats[:total] += 1

          if was_new
            price.save!
            created += 1
            stats[:created] += 1
          elsif was_discarded
            price.save! if price.changed?
            price.undiscard!
            restored += 1
            stats[:restored] += 1
          elsif price.changed?
            price.save!
            updated += 1
            stats[:updated] += 1
          else
            unchanged += 1
            stats[:unchanged] += 1
          end
        end

        {
          synced_count: created + updated + unchanged + restored,
          created_count: created,
          updated_count: updated,
          unchanged_count: unchanged,
          restored_count: restored,
          skipped_count: skipped,
          by_provider: by_provider
        }
      end

      def better_registry_entry?(candidate, existing)
        return true if candidate[:has_explicit_cached] && !existing[:has_explicit_cached]
        return false if !candidate[:has_explicit_cached] && existing[:has_explicit_cached]

        candidate[:is_canonical_key] && !existing[:is_canonical_key]
      end

      def active_profile_snapshot
        return [] unless defined?(Ai::Profile)

        Ai::Profile.kept.order(:key).map do |profile|
          provider = profile.provider.to_s.downcase
          model = profile.model.to_s.strip
          clean_model = model.sub(%r{^[^/]+/}, "")
          price = Ai::Price.kept.find_by(provider: provider, model: model) ||
                  Ai::Price.kept.find_by(provider: provider, model: clean_model) ||
                  Ai::Price.kept.find_by(model: clean_model)

          {
            key: profile.key,
            provider: provider,
            model: model,
            enabled: profile.enabled,
            priced: price.present?,
            input: price&.input_cost_per_million&.to_f,
            cached: price&.cached_cost_per_million&.to_f,
            output: price&.output_cost_per_million&.to_f,
            currency: price&.currency || AiConstants::Pricing::DEFAULT_CURRENCY
          }
        end
      end

      def build_failure_report(registry_url:, tracked_providers:, http_status:, error:, started_at:)
        {
          success: false,
          registry_url: registry_url,
          http_status: http_status,
          error: error,
          tracked_providers: tracked_providers,
          upstream_entries: 0,
          synced_count: 0,
          created_count: 0,
          updated_count: 0,
          unchanged_count: 0,
          restored_count: 0,
          skipped_count: 0,
          by_provider: {},
          active_profiles: active_profile_snapshot,
          duration_ms: elapsed_ms(started_at)
        }
      end

      def elapsed_ms(started_at)
        ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
      end
    end
  end
end
