# frozen_string_literal: true

# app/services/ai/profile_service.rb
module Ai
  class ProfileService
    Error = Class.new(StandardError)

    DEFAULTS = AiConstants::Defaults::PROFILES

    PRICE_KEYS = %i[
      input_cost_per_million
      cached_cost_per_million
      output_cost_per_million
    ].freeze

    class << self
      def list(params = {})
        ensure_defaults!
        scope = Ai::Profile.all
        if AiConstants::Filter::STATUS_ENABLED.key?(params[:status])
          scope = scope.where(enabled: AiConstants::Filter::STATUS_ENABLED[params[:status]])
        elsif params[:enabled].present? && params[:enabled] != AiConstants::Filter::ALL
          scope = scope.where(enabled: ActiveModel::Type::Boolean.new.cast(params[:enabled]))
        end
        scope = scope.where(provider: params[:provider]) if params[:provider].present? && params[:provider] != AiConstants::Filter::ALL
        scope = scope.where(model: params[:model]) if params[:model].present? && params[:model] != AiConstants::Filter::ALL
        if params[:search].present?
          pattern = "%#{::ActiveRecord::Base.sanitize_sql_like(params[:search].to_s.strip)}%"
          scope = scope.where(
            "name ILIKE :q OR key ILIKE :q OR provider ILIKE :q OR model ILIKE :q",
            q: pattern
          )
        end
        scope
      end

      def find(id_or_key)
        if id_or_key.to_s.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
          Ai::Profile.find(id_or_key)
        else
          Ai::Profile.find_by!(key: id_or_key)
        end
      end

      def create!(attributes)
        attrs = attributes.to_h.symbolize_keys
        pricing_attrs = attrs.extract!(*PRICE_KEYS)
        default_profile = Ai::Profile.find_by(key: AiConstants::ProfileKey::CHAT)
        resolved_provider = (attrs[:provider].presence || default_profile&.provider || AiConstants::Provider.default_provider).to_s.downcase
        attrs[:provider] = resolved_provider
        attrs[:model] = (attrs[:model].presence || default_model_for_provider(resolved_provider, default_profile)).to_s.strip
        attrs[:temperature] = attrs[:temperature].presence || AiConstants::Defaults::TEMPERATURE
        attrs[:max_output_tokens] = attrs[:max_output_tokens].presence || AiConstants::Defaults::MAX_OUTPUT_TOKENS
        attrs[:context_max_tokens] = attrs[:context_max_tokens].presence || AiConstants::Defaults::CONTEXT_MAX_TOKENS
        attrs[:history_max_messages] = attrs[:history_max_messages].presence || AiConstants::Defaults::HISTORY_MAX_MESSAGES
        attrs[:timeout_seconds] = attrs[:timeout_seconds].presence || AiConstants::Defaults::TIMEOUT_SECONDS
        attrs[:enabled] = true if attrs[:enabled].nil?

        normalized_key = attrs[:key].to_s.strip
        existing_profile = Ai::Profile.with_discarded.find_by(key: normalized_key) if normalized_key.present?
        if existing_profile && (existing_profile.discarded? || AiConstants::ProfileKey::ALL.include?(normalized_key))
          existing_profile.undiscard! if existing_profile.discarded?
          existing_profile.update!(attrs)
          profile = existing_profile
        else
          profile = Ai::Profile.create!(attrs)
        end

        upsert_model_price!(profile.provider, profile.model, pricing_attrs)
        profile
      end

      def update!(profile, attributes)
        attrs = attributes.to_h.symbolize_keys
        pricing_attrs = attrs.extract!(*PRICE_KEYS)
        attrs[:provider] = attrs[:provider].to_s.downcase if attrs[:provider].present?
        attrs[:model] = attrs[:model].to_s.strip if attrs[:model].present?
        attrs[:temperature] = profile.temperature || AiConstants::Defaults::TEMPERATURE if attrs.key?(:temperature) && attrs[:temperature].blank?
        attrs[:max_output_tokens] = profile.max_output_tokens || AiConstants::Defaults::MAX_OUTPUT_TOKENS if attrs.key?(:max_output_tokens) && attrs[:max_output_tokens].blank?
        attrs[:context_max_tokens] = profile.context_max_tokens || AiConstants::Defaults::CONTEXT_MAX_TOKENS if attrs.key?(:context_max_tokens) && attrs[:context_max_tokens].blank?
        attrs[:history_max_messages] = profile.history_max_messages || AiConstants::Defaults::HISTORY_MAX_MESSAGES if attrs.key?(:history_max_messages) && attrs[:history_max_messages].blank?
        attrs[:timeout_seconds] = profile.timeout_seconds || AiConstants::Defaults::TIMEOUT_SECONDS if attrs.key?(:timeout_seconds) && attrs[:timeout_seconds].blank?
        profile.update!(attrs)
        upsert_model_price!(profile.provider, profile.model, pricing_attrs)
        profile
      end

      def destroy!(profile)
        if AiConstants::ProfileKey::ALL.include?(profile.key)
          raise Error, "System default AI profile cannot be deleted: #{profile.key}"
        end

        profile.discard!
      end

      def sync_prices!
        Ai::PriceSyncService.sync!.to_i
      end

      def config
        ensure_defaults!
        chat_profile = Ai::Profile.find_by(key: AiConstants::ProfileKey::CHAT)
        default_prov = chat_profile&.provider.presence || AiConstants::Provider.default_provider
        prices_by_provider = Ai::Price.kept.order(:model).group_by(&:provider)
        profile_models_by_provider = Ai::Profile.group(:provider, :model).pluck(:provider, :model).group_by(&:first)
        run_models_by_provider = Ai::Run.group(:provider, :model).pluck(:provider, :model).group_by(&:first)
        all_provider_keys = (AiConstants::Provider::ALL + prices_by_provider.keys + profile_models_by_provider.keys).uniq

        provider_items = all_provider_keys.map do |provider_key|
          active_profile_model = (profile_models_by_provider[provider_key] || [])
            .map(&:last)
            .find { |m| m.present? && !Ai::ModelDeprecationService.deprecated?(provider_key, m) }
          default_model = active_profile_model || default_model_for_provider(provider_key)
          if default_model.present? && Ai::ModelDeprecationService.deprecated?(provider_key, default_model)
            default_model = Ai::ModelDeprecationService.next_adjacent_model(
              provider: provider_key,
              current_model: default_model
            )
          end
          db_prices = prices_by_provider[provider_key] || []
          price_lookup = {}

          db_prices.each do |price|
            price_lookup[price.model] = {
              input_cost_per_million: price.input_cost_per_million.to_f,
              cached_cost_per_million: price.cached_cost_per_million.to_f,
              output_cost_per_million: price.output_cost_per_million.to_f,
              currency: price.currency
            }
          end

          ranked_models = Ai::ModelDeprecationService.ranked_chat_models(provider: provider_key)
          ranked_index = ranked_models.each_with_index.to_h

          ordered_model_names = []
          ranked_models.each { |m| ordered_model_names << m }
          ordered_model_names << default_model if default_model.present?
          (profile_models_by_provider[provider_key] || []).each { |(_, m)| ordered_model_names << m if m.present? }
          db_prices.each { |p| ordered_model_names << p.model if AiConstants::Provider.chat_model?(p.model) }
          (run_models_by_provider[provider_key] || []).each { |(_, m)| ordered_model_names << m if m.present? && AiConstants::Provider.chat_model?(m) }
          ordered_model_names.uniq!
          ordered_model_names.reject! { |model_name| Ai::ModelDeprecationService.deprecated?(provider_key, model_name) }

          models = ordered_model_names.map do |model_name|
            rates = price_lookup[model_name]
            {
              model: model_name,
              input_cost_per_million: rates ? rates[:input_cost_per_million] : nil,
              cached_cost_per_million: rates ? rates[:cached_cost_per_million] : nil,
              output_cost_per_million: rates ? rates[:output_cost_per_million] : nil,
              currency: rates ? rates[:currency] : AiConstants::Pricing::DEFAULT_CURRENCY
            }
          end

          models.sort_by! do |entry|
            model_name = entry[:model]
            rates = price_lookup[model_name]
            if rates
              input_cost = rates[:input_cost_per_million].to_d
              total_cost = input_cost + rates[:output_cost_per_million].to_d
              [ 0, total_cost, input_cost, model_name ]
            else
              [ 1, ranked_index.fetch(model_name, Float::INFINITY), 0.to_d, model_name ]
            end
          end

          {
            key: provider_key,
            label: AiConstants::Provider.config_for(provider_key)&.dig(:label) || provider_key.titleize,
            configured: provider_configured?(provider_key),
            default_model: default_model,
            models: models
          }
        end

        resolved_default_model = chat_profile&.model.presence || default_model_for_provider(default_prov, chat_profile)
        if resolved_default_model.present? && Ai::ModelDeprecationService.deprecated?(default_prov, resolved_default_model)
          resolved_default_model = Ai::ModelDeprecationService.next_adjacent_model(
            provider: default_prov,
            current_model: resolved_default_model
          )
        end

        {
          default_provider: default_prov,
          default_model: resolved_default_model,
          defaults: {
            temperature: AiConstants::Defaults::TEMPERATURE,
            max_output_tokens: AiConstants::Defaults::MAX_OUTPUT_TOKENS,
            context_max_tokens: AiConstants::Defaults::CONTEXT_MAX_TOKENS,
            history_max_messages: AiConstants::Defaults::HISTORY_MAX_MESSAGES,
            timeout_seconds: AiConstants::Defaults::TIMEOUT_SECONDS
          },
          features: AiConstants::RunFeature::ALL,
          run_statuses: AiConstants::RunStatus::ALL,
          profile_statuses: AiConstants::Filter::STATUS_ENABLED.keys,
          profile_key_presets: DEFAULTS.map { |key, cfg| { key: key, name: cfg[:name] } },
          providers: provider_items
        }
      end

      def resolve!(key)
        normalized_key = key.presence || AiConstants::ProfileKey::CHAT
        profile = Ai::Profile.with_discarded.find_by(key: normalized_key)
        if profile.nil? && AiConstants::ProfileKey::ALL.include?(normalized_key)
          profile = create_default!(normalized_key)
        end
        raise Error, "Unknown AI profile: #{normalized_key}" unless profile
        raise Error, "AI profile is disabled: #{normalized_key}" unless profile.enabled?

        profile
      end

      def slash_presets
        ensure_defaults!
        Ai::Profile.kept.where(enabled: true).where.not(key: AiConstants::ProfileKey::CHAT).order(:key).map do |profile|
          {
            key: profile.key,
            name: profile.name.presence || profile.key.titleize,
            command: command_for(profile.key),
            description: preset_description_for(profile)
          }
        end
      end

      def command_for(key)
        "/#{key.to_s.strip.downcase.tr('_', '-')}"
      end

      def resolve_slash_command(raw_text)
        text = raw_text.to_s
        return { profile_key: nil, content: text, slash_command: nil } unless text.lstrip.start_with?("/")

        match = text.lstrip.match(%r{\A/([a-z0-9_-]+)(?:\s+([\s\S]*))?\z}i)
        return { profile_key: nil, content: text, slash_command: nil } unless match

        cmd = match[1].to_s.downcase
        rest = match[2].to_s.strip
        ensure_defaults!
        normalized_key = cmd.tr("-", "_")
        profile = Ai::Profile.kept.where(enabled: true).find_by("LOWER(key) = ?", normalized_key)
        return { profile_key: nil, content: text, slash_command: nil } unless profile

        {
          profile_key: profile.key,
          content: rest.presence || profile.name.presence || cmd,
          slash_command: cmd
        }
      end

      def create_defaults!
        AiConstants::ProfileKey::ALL.each { |key| create_default!(key) }
      end

      def sync_defaults!(provider: AiConstants::Provider.default_provider, model: nil)
        target_provider = provider.to_s.downcase
        target_model = model.presence ||
          AiConstants::Provider.config_for(target_provider)&.dig(:model) ||
          SettingService.get(SettingConstants::Keys::AI_GEMINI_MODEL)

        created_count = 0
        updated_count = 0
        unchanged_count = 0
        restored_count = 0
        profiles = []

        DEFAULTS.each do |key, attributes|
          profile = Ai::Profile.with_discarded.find_or_initialize_by(key: key)
          was_new = profile.new_record?
          was_discarded = profile.discarded?

          if was_new
            profile.assign_attributes(
              attributes.merge(
                provider: target_provider,
                model: target_model,
                enabled: true,
                timeout_seconds: AiConstants::Defaults::TIMEOUT_SECONDS
              )
            )
          else
            profile.assign_attributes(
              provider: target_provider,
              model: target_model,
              max_output_tokens: attributes[:max_output_tokens],
              context_max_tokens: attributes[:context_max_tokens],
              enabled: true
            )
          end

          changed = profile.changed?
          profile.undiscard! if was_discarded
          profile.save! if was_new || changed

          status = if was_new
            created_count += 1
            "CREATED"
          elsif was_discarded
            restored_count += 1
            updated_count += 1 if changed
            "RESTORED"
          elsif changed
            updated_count += 1
            "UPDATED"
          else
            unchanged_count += 1
            "UNCHANGED"
          end

          profiles << {
            key: profile.key,
            provider: profile.provider,
            model: profile.model,
            max_output_tokens: profile.max_output_tokens,
            context_max_tokens: profile.context_max_tokens,
            enabled: profile.enabled?,
            status: status
          }
        end

        {
          provider: target_provider,
          model: target_model,
          created_count: created_count,
          updated_count: updated_count,
          unchanged_count: unchanged_count,
          restored_count: restored_count,
          profiles: profiles
        }
      end

      def prompt_for(profile, **values)
        prompt = profile.system_prompt.to_s
        return nil if prompt.blank?

        formatted_values = values.symbolize_keys.transform_values do |val|
          Ai::ToonService.json_to_toon(val)
        end

        interpolated = begin
          prompt % formatted_values
        rescue KeyError
          prompt
        end

        Ai::ToonService.json_to_toon(interpolated)
      end

      private

      def preset_description_for(profile)
        first_line = profile.system_prompt.to_s.lines.map(&:strip).find(&:present?)
        first_line.present? ? first_line.truncate(120, omission: "...") : profile.name
      end

      def provider_configured?(provider_key)
        key = AiConstants::Provider.config_for(provider_key)&.dig(:api_key).to_s.strip
        !key.empty? && !key.downcase.include?("changeme")
      end

      def default_model_for_provider(provider_key, default_profile = nil)
        return default_profile.model if default_profile && default_profile.provider == provider_key && default_profile.model.present?

        existing_profile_model = Ai::Profile.where(provider: provider_key).pick(:model)
        return existing_profile_model if existing_profile_model.present?

        AiConstants::Provider.config_for(provider_key)&.dig(:model) ||
          SettingService.get(SettingConstants::Keys::AI_DEEPSEEK_MODEL)
      end

      def upsert_model_price!(provider, model, pricing_attrs = {})
        return if provider.blank? || model.blank?

        normalized_provider = provider.to_s.downcase
        normalized_model = model.to_s.strip
        price = Ai::Price.with_discarded.find_or_initialize_by(provider: normalized_provider, model: normalized_model)
        has_explicit_rates = pricing_attrs.values.any?(&:present?)

        if price.new_record?
          price.input_cost_per_million = 0.0
          price.cached_cost_per_million = 0.0
          price.output_cost_per_million = 0.0
          price.currency = AiConstants::Pricing::DEFAULT_CURRENCY
        end

        if has_explicit_rates
          price.input_cost_per_million = pricing_attrs[:input_cost_per_million].to_d if pricing_attrs[:input_cost_per_million].present?
          if pricing_attrs[:cached_cost_per_million].present?
            price.cached_cost_per_million = pricing_attrs[:cached_cost_per_million].to_d
          elsif price.cached_cost_per_million.zero? && price.input_cost_per_million.positive?
            price.cached_cost_per_million = (price.input_cost_per_million * AiConstants::Pricing::DEFAULT_CACHE_DISCOUNT_RATIO.to_d).round(AiConstants::Pricing::DECIMAL_PRECISION)
          end
          price.output_cost_per_million = pricing_attrs[:output_cost_per_million].to_d if pricing_attrs[:output_cost_per_million].present?
        end

        price.save! if price.new_record? || price.changed?
        price.undiscard! if price.discarded?
      end

      def ensure_defaults!
        return if Ai::Profile.where(key: AiConstants::ProfileKey::ALL).count >= AiConstants::ProfileKey::ALL.size

        create_defaults!
      end

      def create_default!(key)
        attributes = DEFAULTS.fetch(key)
        default_provider = AiConstants::Provider.default_provider
        profile = Ai::Profile.with_discarded.find_or_create_by!(key: key) do |record|
          record.assign_attributes(
            attributes.merge(
              provider: default_provider,
              model: default_model_for_provider(default_provider),
              enabled: true,
              timeout_seconds: AiConstants::Defaults::TIMEOUT_SECONDS
            )
          )
        end
        if profile.discarded?
          profile.undiscard!
          profile.update!(enabled: true)
        end
        profile
      end
    end
  end
end
