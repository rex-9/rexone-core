# frozen_string_literal: true

module Ai
  # Detects, records, and recovers from upstream AI model deprecations without
  # breaking user-facing requests, while keeping Admin dropdowns clean and alerting
  # super admins of every automatic migration.
  class ModelDeprecationService
    LOG_PREFIX = "[Ai::ModelDeprecationService]".freeze
    ALERT_TTL = 1.hour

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

      def next_adjacent_model(provider:, current_model:)
        normalized_provider = provider.to_s.strip.downcase
        normalized_current = current_model.to_s.strip
        candidates = Array(AiConstants::Provider::FALLBACK_MODELS[normalized_provider])
        available = candidates.reject { |candidate| candidate == normalized_current || deprecated?(normalized_provider, candidate) }
        return nil if available.empty?

        idx = candidates.index(normalized_current)
        if idx
          following = candidates[(idx + 1)..].to_a.find { |candidate| available.include?(candidate) }
          return following if following.present?
        end

        available.first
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
        Rails.error.report(StandardError.new(detail), handled: true)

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

      def static_deprecated?(model)
        AiConstants::Provider::DEPRECATED_MODEL_PATTERNS.any? { |pattern| model.match?(pattern) }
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
