# frozen_string_literal: true

# app/services/setting_service.rb
class SettingService
  CACHE_KEY        = "settings:all:v1".freeze
  PUBLIC_CACHE_KEY = "settings:public:v1".freeze
  CACHE_TTL        = 60.seconds

  class << self
    # Idempotently ensures every registry key exists in settings and keeps
    # labels, descriptions, types, defaults, and allowed_values synced without
    # overwriting an operator's saved runtime value.
    def sync_defaults!
      SettingConstants::REGISTRY.each do |entry|
        setting = Setting.unscoped.find_or_initialize_by(key: entry[:key])
        is_new = setting.new_record?
        previous_default = setting.default_value

        setting.assign_attributes(
          category: entry[:category],
          label: entry[:label],
          description: entry[:description],
          value_type: entry[:value_type],
          default_value: entry[:default_value].to_s,
          allowed_values: entry[:allowed_values] || [],
          is_public: entry[:is_public] == true,
          discarded_at: nil
        )
        setting.value = entry[:default_value].to_s if is_new || setting.value == previous_default
        setting.save!
      end

      Setting.unscoped.where.not(key: SettingConstants::REGISTRY_BY_KEY.keys).delete_all
      clear_cache!
      Setting.count
    end

    def get(key, default: nil)
      all_map = cached_settings_map
      return all_map[key] if all_map.key?(key)

      fallback = fallback_from_registry(key)
      fallback.nil? ? default : fallback
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid
      fallback = fallback_from_registry(key)
      fallback.nil? ? default : fallback
    end

    def public_map
      return {} unless table_available?

      Rails.cache.fetch(PUBLIC_CACHE_KEY, expires_in: CACHE_TTL) do
        Setting.public_only.each_with_object({}) do |setting, result|
          result[setting.key] = setting.typed_value
        end
      end
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid
      {}
    end

    def update!(setting, value:)
      normalized = normalize_value(setting, value)
      setting.update!(value: normalized)
      setting
    end

    def reset!(setting)
      setting.update!(value: setting.default_value)
      setting
    end

    def integration_statuses
      SettingConstants::INTEGRATION_REQUIREMENTS.map do |integration|
        missing_env_keys = integration[:env_keys].reject do |env_key|
          AppConfig.const_defined?(env_key, false) && AppConfig.const_get(env_key).present?
        end
        active = if integration[:active_when]
          get(integration[:active_when][:key]).to_s.downcase == integration[:active_when][:value]
        else
          true
        end

        {
          key: integration[:key],
          category: integration[:category],
          label: integration[:label],
          active: active,
          configured: missing_env_keys.empty?,
          missing_env_keys: missing_env_keys,
          setting_keys: integration[:setting_keys]
        }
      end
    end

    def clear_cache!
      Rails.cache.delete(CACHE_KEY)
      Rails.cache.delete(PUBLIC_CACHE_KEY)
    rescue StandardError
      nil
    end

    private

    def cached_settings_map
      return {} unless table_available?

      Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) do
        Setting.order(:key).each_with_object({}) do |setting, map|
          map[setting.key] = setting.typed_value
        end
      end
    end

    def table_available?
      Setting.table_exists?
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid
      false
    end

    def fallback_from_registry(key)
      entry = SettingConstants::REGISTRY_BY_KEY[key]
      return nil unless entry

      Setting.cast_value(entry[:value_type], entry[:default_value])
    end

    def normalize_value(setting, value)
      return "" if value.nil?
      if setting.value_type == SettingConstants::ValueType::BOOLEAN
        (ActiveModel::Type::Boolean.new.cast(value) == true).to_s
      else
        value.to_s
      end
    end
  end
end
