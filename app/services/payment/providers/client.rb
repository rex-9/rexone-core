# frozen_string_literal: true

# app/services/payment/providers/client.rb
module Payment
  module Providers
    class Client
      class << self
        delegate :create_customer,
                 :create_checkout_session,
                 :cancel_subscription,
                 :resume_subscription,
                 :create_coupon,
                 :update_coupon,
                 :discard_coupon,
                 :undiscard_coupon,
                 :destroy_coupon,
                 to: :stripe_provider

        def create_product(attributes)
          attrs = attributes.symbolize_keys

          if attrs[:unit_amount].to_i.zero?
            return create_local_product(attrs.except(:enable_stripe).merge(unit_amount: 0, interval: nil, stripe_product_id: nil, stripe_price_id: nil))
          end

          if stripe_enabled_for_create?(attrs)
            stripe_provider.create_product(attrs.except(:enable_stripe))
          else
            create_local_product(
              attrs.except(:enable_stripe).merge(
                stripe_product_id: nil,
                stripe_price_id: nil
              )
            )
          end
        end

        def update_product(product_id, attributes)
          attrs = attributes.symbolize_keys
          product = Payment::Product.with_discarded.find(product_id)

          if product.free?
            if product.available_on_stripe? && product.stripe_product_id.present?
              return stripe_provider.update_product(product_id, attrs.except(:enable_stripe))
            end

            return update_local_product(product, attrs.except(:enable_stripe))
          end

          target_stripe = stripe_enabled_for_update?(product, attrs)

          if target_stripe
            if product.stripe_product_id.present? && product.stripe_price_id.present?
              stripe_provider.update_product(product_id, attrs.except(:enable_stripe))
            else
              stripe_provider.attach_product(product, attrs.except(:enable_stripe))
            end
          elsif product.available_on_stripe?
            disable_stripe_and_update_local(product, attrs.except(:enable_stripe))
          else
            update_local_product(product, attrs.except(:enable_stripe))
          end
        end

        def discard_product(product_id)
          product = Payment::Product.with_discarded.find(product_id)
          if product.available_on_stripe? && product.stripe_product_id.present?
            stripe_provider.discard_product(product_id)
          else
            product.update!(active: false)
            product.discard
            { data: product }
          end
        end

        def undiscard_product(product_id)
          product = Payment::Product.with_discarded.find(product_id)
          if product.available_on_stripe? && product.stripe_product_id.present?
            stripe_provider.undiscard_product(product_id)
          else
            product.undiscard
            product.update!(active: true)
            { data: product }
          end
        end

        def get_session(session_id, provider: nil, user_id: nil)
          provider(provider).get_session(session_id, user_id: user_id)
        end

        def verify_purchase(provider: nil, **kwargs)
          provider(provider).verify_purchase(**kwargs)
        end

        def supported_webhook_event?(event_type, provider: nil)
          provider(provider).supported_webhook_event?(event_type)
        end

        def verify_webhook(payload, signature, provider: nil)
          provider(provider).verify_webhook(payload, signature)
        end

        def process_webhook(event, provider: nil)
          provider(provider).process_webhook(event)
        end

        def for_provider(name)
          provider(name)
        end

        def reset_providers!
          @stripe = nil
          @google_play = nil
          @app_store = nil
        end

        private

        def stripe_enabled_for_create?(attributes)
          return true unless attributes.key?(:enable_stripe)

          cast_boolean(attributes[:enable_stripe])
        end

        def stripe_enabled_for_update?(product, attributes)
          return product.available_on_stripe? unless attributes.key?(:enable_stripe)

          cast_boolean(attributes[:enable_stripe])
        end

        def cast_boolean(value)
          ActiveModel::Type::Boolean.new.cast(value) == true
        end

        def create_local_product(attributes)
          product = Payment::Product.new(
            name: attributes[:name],
            description: attributes[:description],
            unit_amount: attributes[:unit_amount].to_i,
            currency: attributes[:currency] || PaymentConstants::Currency::USD,
            interval: attributes[:interval],
            active: attributes.fetch(:active, true),
            code: attributes[:code],
            consumable: cast_boolean(attributes.fetch(:consumable, false)),
            stripe_product_id: attributes[:stripe_product_id],
            stripe_price_id: attributes[:stripe_price_id],
            google_play_product_id: attributes[:google_play_product_id],
            app_store_product_id: attributes[:app_store_product_id]
          )
          if product.save
            { data: product }
          else
            { error: product.errors.full_messages.to_sentence }
          end
        end

        def disable_stripe_and_update_local(product, attributes)
          allowed_attrs = local_update_attributes(attributes).merge(stripe_product_id: nil, stripe_price_id: nil)
          candidate = Payment::Product.with_discarded.find(product.id)
          candidate.assign_attributes(allowed_attrs)
          unless candidate.valid?
            return { error: candidate.errors.full_messages.to_sentence }
          end

          if product.stripe_product_id.present? || product.stripe_price_id.present?
            deactivation = stripe_provider.deactivate_product_records(product)
            return deactivation if deactivation[:error]
          end

          product.assign_attributes(allowed_attrs)
          if product.save
            { data: product }
          else
            { error: product.errors.full_messages.to_sentence }
          end
        end

        def update_local_product(product, attributes)
          if product.free? && attributes.key?(:unit_amount) && attributes[:unit_amount].to_i.positive?
            return { error: "Free products cannot be converted to premium products" }
          end

          if product.premium? && attributes.key?(:unit_amount) && attributes[:unit_amount].to_i.zero?
            return { error: "Premium products cannot be converted to free products" }
          end

          product.assign_attributes(local_update_attributes(attributes))
          if product.save
            { data: product }
          else
            { error: product.errors.full_messages.to_sentence }
          end
        end

        def local_update_attributes(attributes)
          attrs = attributes.slice(
            :name, :description, :unit_amount, :currency, :interval, :active,
            :consumable, :google_play_product_id, :app_store_product_id
          )
          attrs[:consumable] = cast_boolean(attrs[:consumable]) if attrs.key?(:consumable)
          attrs
        end

        def stripe_provider
          @stripe ||= Stripe.new
        end

        def provider(name = nil)
          provider_name = name.presence || default_provider
          case provider_name.to_s.downcase
          when PaymentConstants::Provider::GOOGLE_PLAY
            @google_play ||= GooglePlay.new
          when PaymentConstants::Provider::APP_STORE
            @app_store ||= AppStore.new
          else
            stripe_provider
          end
        end

        def default_provider
          if defined?(AppConfig::PAYMENT_PROVIDER) && AppConfig::PAYMENT_PROVIDER.present?
            AppConfig::PAYMENT_PROVIDER
          else
            PaymentConstants::Provider::STRIPE
          end
        end
      end
    end
  end
end
