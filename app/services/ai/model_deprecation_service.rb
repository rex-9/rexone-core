# frozen_string_literal: true

module Ai
  # Detects, records, and recovers from upstream AI model deprecations without
  # breaking user-facing requests, while keeping Admin dropdowns clean and alerting
  # super admins of every automatic migration.
  class ModelDeprecationService
    LOG_PREFIX = "[Ai::ModelDeprecationService]".freeze
    ALERT_TTL = 1.hour
    QUOTA_COOLDOWN_TTL = 5.minutes

    class << self
      def deprecated?(provider, model)
        normalized_model = model.to_s.strip
        return false if normalized_model.blank?

        normalized_provider = provider.to_s.strip.downcase
        return true if static_deprecated?(normalized_model)

        entry = normalize_entry(normalized_provider, normalized_model)
        persisted_entries.include?(entry)
      end

      def mark_deprecated!(provider:, model:)
        entry = normalize_entry(provider, model)
        return false if entry.blank?

        current = persisted_entries
        unless current.include?(entry)
          updated = (current + [ entry ]).uniq.join(",")
          upsert_deprecated_setting!(updated)
        end

        normalized_provider = provider.to_s.strip.downcase
        normalized_model = model.to_s.strip
        Ai::Price.kept.where(provider: normalized_provider, model: normalized_model).find_each(&:discard!)
        true
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} mark_deprecated! failed for #{entry}: #{e.message}")
        false
      end

      def mark_quota_cooldown!(provider:, model:, ttl: QUOTA_COOLDOWN_TTL)
        key = quota_cooldown_key(provider, model)
        return false if key.blank?

        Rails.cache.write(key, true, expires_in: ttl)
        true
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} mark_quota_cooldown! failed for #{provider}/#{model}: #{e.message}")
        false
      end

      def in_quota_cooldown?(provider, model)
        key = quota_cooldown_key(provider, model)
        return false if key.blank?

        Rails.cache.read(key) == true
      rescue StandardError
        false
      end

      def clear_quota_cooldown!(provider:, model:)
        key = quota_cooldown_key(provider, model)
        return false if key.blank?

        Rails.cache.delete(key)
        true
      rescue StandardError
        false
      end

      def ranked_chat_models(provider:)
        normalized_provider = provider.to_s.strip.downcase
        return [] if normalized_provider.blank?

        priced_chat_entries(normalized_provider).map { |entry| entry[:model] }
      end

      def fallback_candidates(provider:, current_model:, deprioritize_cooldown: true)
        normalized_provider = provider.to_s.strip.downcase
        normalized_current = current_model.to_s.strip
        return [] if normalized_provider.blank?

        entries = priced_chat_entries(normalized_provider, stable_only: true)
        alternatives = entries.reject { |entry| entry[:model] == normalized_current }

        if alternatives.empty?
          entries = priced_chat_entries(normalized_provider, stable_only: false)
          alternatives = entries.reject { |entry| entry[:model] == normalized_current }
        end

        return [] if alternatives.empty?

        order_fallback_candidates(
          normalized_provider: normalized_provider,
          normalized_current: normalized_current,
          entries: entries,
          alternatives: alternatives,
          deprioritize_cooldown: deprioritize_cooldown
        )
      end

      def live_transcribe_fallback_candidates(provider:, current_model:, deprioritize_cooldown: true)
        normalized_provider = provider.to_s.strip.downcase
        normalized_current = current_model.to_s.strip
        return [] if normalized_provider.blank?

        entries = priced_live_transcribe_entries(normalized_provider)
        alternatives = entries.reject { |entry| entry[:model] == normalized_current }
        return [] if alternatives.empty?

        order_fallback_candidates(
          normalized_provider: normalized_provider,
          normalized_current: normalized_current,
          entries: entries,
          alternatives: alternatives,
          deprioritize_cooldown: deprioritize_cooldown
        )
      end

      def next_adjacent_model(provider:, current_model:)
        fallback_candidates(provider: provider, current_model: current_model).first
      end

      def recover!(profile:, failed_model:, raw_error: nil)
        normalized_provider = profile.provider.to_s.strip.downcase
        normalized_failed = failed_model.to_s.strip
        return nil if normalized_provider.blank? || normalized_failed.blank?

        mark_deprecated!(provider: normalized_provider, model: normalized_failed)
        replacement = next_adjacent_model(provider: normalized_provider, current_model: normalized_failed)

        if replacement.present?
          profile.update!(model: replacement) if profile.model != replacement
          Ai::Profile.kept.where(provider: normalized_provider, model: normalized_failed).where.not(id: profile.id).find_each do |other|
            other.update!(model: replacement)
          end
          sync_provider_default_setting!(provider: normalized_provider, failed_model: normalized_failed, replacement: replacement)
        end

        notify_super_admins!(
          profile: profile,
          provider: normalized_provider,
          deprecated_model: normalized_failed,
          replacement_model: replacement,
          raw_error: raw_error
        )

        replacement
      end

      def notify_super_admins!(profile:, provider:, deprecated_model:, replacement_model:, raw_error: nil)
        alert_key = "ai:deprecated_model_alert:#{provider}:#{deprecated_model}"
        return false unless Rails.cache.write(alert_key, true, expires_in: ALERT_TTL, unless_exist: true)

        summary = if replacement_model.present?
          "Model '#{deprecated_model}' (#{provider}) returned a deprecation error on profile '#{profile.key}'. Auto-switched to '#{replacement_model}'."
        else
          "Model '#{deprecated_model}' (#{provider}) returned a deprecation error on profile '#{profile.key}', and no fallback model was available."
        end
        detail = raw_error.present? ? "#{summary} Upstream error: #{raw_error.to_s.truncate(240)}" : summary
        Rails.logger.warn("#{LOG_PREFIX} #{detail}")
        ErrorReporterService.report(StandardError.new(detail))

        return true unless defined?(Iam::Role)

        super_admins = User.kept.joins(:roles).where(iam_roles: { name: IamConstants::Role::SUPER_ADMIN }).distinct
        super_admins.find_each do |admin|
          NotificationService::Center.ai_model_deprecated(
            admin,
            profile: profile,
            provider: provider,
            deprecated_model: deprecated_model,
            replacement_model: replacement_model,
            raw_error: raw_error
          )
        end
        true
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} Super admin alert failed: #{e.message}")
        false
      end

      private

      def order_fallback_candidates(normalized_provider:, normalized_current:, entries:, alternatives:, deprioritize_cooldown:)
        current_entry = entries.find { |entry| entry[:model] == normalized_current }
        anchor_key = current_entry ? current_entry[:sort_key] : price_sort_key_for(normalized_provider, normalized_current)
        ordered = if anchor_key.nil?
          alternatives.map { |entry| entry[:model] }
        else
          upper = alternatives.select { |entry| (entry[:sort_key] <=> anchor_key) > 0 }
          lower = alternatives.select { |entry| (entry[:sort_key] <=> anchor_key) < 0 }.reverse

          interleaved = []
          max_length = [ upper.length, lower.length ].max
          max_length.times do |idx|
            interleaved << upper[idx][:model] if upper[idx]
            interleaved << lower[idx][:model] if lower[idx]
          end
          interleaved
        end

        return ordered unless deprioritize_cooldown

        cooled, healthy = ordered.partition { |model| in_quota_cooldown?(normalized_provider, model) }
        healthy + cooled
      end

      def priced_chat_entries(normalized_provider, stable_only: false)
        priced_entries(normalized_provider) do |model_name|
          stable_only ? AiConstants::Provider.fallback_chat_model?(model_name) : AiConstants::Provider.chat_model?(model_name)
        end
      end

      def priced_live_transcribe_entries(normalized_provider)
        priced_entries(normalized_provider) do |model_name|
          AiConstants::Provider.live_transcribe_model?(model_name)
        end
      end

      def priced_entries(normalized_provider)
        db_entries = Ai::Price.kept.where(provider: normalized_provider).filter_map do |price|
          model_name = price.model.to_s.strip
          next unless yield(model_name)
          next if deprecated?(normalized_provider, model_name)

          input_cost = price.input_cost_per_million.to_d
          output_cost = price.output_cost_per_million.to_d
          total_cost = input_cost + output_cost
          {
            model: model_name,
            input_cost: input_cost,
            total_cost: total_cost,
            sort_key: [ total_cost, input_cost, model_name ]
          }
        end

        entries = if db_entries.any?
          db_entries
        else
          baseline_rates = AiConstants::Pricing::BASELINE_RATES[normalized_provider] || {}
          baseline_rates.filter_map do |model_name, rates|
            next unless yield(model_name)
            next if deprecated?(normalized_provider, model_name)

            input_cost = rates[:input].to_d
            output_cost = rates[:output].to_d
            total_cost = input_cost + output_cost
            {
              model: model_name,
              input_cost: input_cost,
              total_cost: total_cost,
              sort_key: [ total_cost, input_cost, model_name ]
            }
          end
        end

        entries.sort_by { |entry| entry[:sort_key] }
      end

      def price_sort_key_for(normalized_provider, normalized_model)
        return nil if normalized_model.blank?

        price = Ai::Price.with_discarded.find_by(provider: normalized_provider, model: normalized_model)
        if price
          input_cost = price.input_cost_per_million.to_d
          total_cost = input_cost + price.output_cost_per_million.to_d
          return [ total_cost, input_cost, normalized_model ]
        end

        rates = AiConstants::Pricing::BASELINE_RATES.dig(normalized_provider, normalized_model)
        return nil unless rates

        input_cost = rates[:input].to_d
        total_cost = input_cost + rates[:output].to_d
        [ total_cost, input_cost, normalized_model ]
      end

      def static_deprecated?(model)
        AiConstants::Provider::DEPRECATED_MODEL_PATTERNS.any? { |pattern| model.match?(pattern) }
      end

      def quota_cooldown_key(provider, model)
        prov = provider.to_s.strip.downcase
        mod = model.to_s.strip
        return "" if prov.blank? || mod.blank?

        "ai:quota_cooldown:#{prov}:#{mod}"
      end

      def normalize_entry(provider, model)
        prov = provider.to_s.strip.downcase
        mod = model.to_s.strip
        return "" if prov.blank? || mod.blank?

        "#{prov}:#{mod}"
      end

      def persisted_entries
        SettingService.get(SettingConstants::Keys::AI_DEPRECATED_MODELS)
                      .to_s
                      .split(",")
                      .map(&:strip)
                      .reject(&:blank?)
      end

      def upsert_deprecated_setting!(value)
        entry = SettingConstants::REGISTRY_BY_KEY.fetch(SettingConstants::Keys::AI_DEPRECATED_MODELS)
        setting = Setting.unscoped.find_or_initialize_by(key: entry[:key])
        setting.assign_attributes(
          category: entry[:category],
          label: entry[:label],
          description: entry[:description],
          value_type: entry[:value_type],
          default_value: entry[:default_value].to_s,
          allowed_values: entry[:allowed_values] || [],
          is_public: entry[:is_public] == true,
          discarded_at: nil,
          value: value
        )
        setting.save!
        SettingService.clear_cache!
      end

      def sync_provider_default_setting!(provider:, failed_model:, replacement:)
        model_key = AiConstants::Provider::SPECS.dig(provider, :model_key)
        return if model_key.blank?

        setting = Setting.kept.find_by(key: model_key)
        return unless setting && setting.value.to_s.strip == failed_model

        SettingService.update!(setting, value: replacement)
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} Setting default sync skipped: #{e.message}")
      end
    end
  end
end
