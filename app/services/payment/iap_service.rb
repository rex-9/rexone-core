# frozen_string_literal: true

# app/services/payment/iap_service.rb
module Payment
  class IapService
    class << self
      def verify_and_provision(
        user:,
        provider:,
        product: nil,
        product_id: nil,
        store_product_id: nil,
        transaction_id: nil,
        purchase_token: nil,
        receipt_data: nil,
        package_name: nil,
        coupon_code: nil
      )
        provider_name = provider.to_s.strip.downcase

        unless PaymentConstants::Provider::IN_APP.include?(provider_name)
          return { error: MessageService::Payment.t(MessageService::Payment::UNSUPPORTED_PROVIDER, provider: provider) }
        end

        if coupon_code.present?
          return { error: MessageService::Payment.t(MessageService::Payment::IAP_COUPONS_NOT_SUPPORTED) }
        end

        resolved_product, resolution_error = resolve_product(
          product: product,
          product_id: product_id,
          store_product_id: store_product_id,
          provider: provider_name
        )
        return resolution_error if resolution_error

        if resolved_product.free?
          return { error: MessageService::Payment.t(MessageService::Payment::FREE_PRODUCT_NOT_SUPPORTED) }
        end

        unless resolved_product.in_app?
          return { error: MessageService::Payment.t(MessageService::Payment::IN_APP_NOT_SUPPORTED) }
        end

        channel_error = validate_provider_channel(resolved_product, provider_name)
        return channel_error if channel_error

        cross_provider_expiry_floor = cross_provider_subscription_expiry_floor(
          user: user,
          product: resolved_product,
          provider: provider_name
        )

        result = Providers::Client.verify_purchase(
          provider: provider_name,
          user: user,
          product: resolved_product,
          transaction_id: transaction_id,
          purchase_token: purchase_token,
          receipt_data: receipt_data,
          package_name: package_name
        )

        access = preserve_cross_provider_access_floor(
          user: user,
          product: resolved_product,
          access: result[:access],
          expiry_floor: cross_provider_expiry_floor
        )

        {
          success: true,
          verified: true,
          product_id: resolved_product.id,
          provider: provider_name,
          purchase: result[:purchase],
          subscription: result[:subscription],
          access: access
        }
      rescue Providers::Error => error
        { error: error.message }
      rescue ActiveRecord::RecordNotFound
        raise
      rescue StandardError => error
        Rails.logger.error("[IAP] Purchase verification failed: #{error.message}\n#{error.backtrace.first(5).join("\n")}")
        { error: MessageService::Payment.t(MessageService::Payment::VERIFICATION_FAILED) }
      end

      private

      def resolve_product(product:, product_id:, store_product_id:, provider:)
        if product.present?
          return [ product, nil ]
        end

        normalized_sku = store_product_id.to_s.strip.presence

        if product_id.present?
          found = Payment::Product.active.find(product_id)
          if normalized_sku.present? && found.store_id_for(provider) != normalized_sku
            return [ nil, { error: MessageService::Payment.t(MessageService::Payment::PRODUCT_STORE_MISMATCH) } ]
          end

          return [ found, nil ]
        end

        if normalized_sku.present?
          found = find_by_store_sku!(provider, normalized_sku)
          return [ found, nil ]
        end

        [ nil, { error: MessageService::Payment.t(MessageService::Payment::PRODUCT_IDENTIFIER_REQUIRED) } ]
      end

      def find_by_store_sku!(provider, sku)
        case provider
        when PaymentConstants::Provider::GOOGLE_PLAY
          Payment::Product.active.find_by!(google_play_product_id: sku)
        when PaymentConstants::Provider::APP_STORE
          Payment::Product.active.find_by!(app_store_product_id: sku)
        end
      end

      def validate_provider_channel(product, provider_name)
        case provider_name
        when PaymentConstants::Provider::GOOGLE_PLAY
          unless product.available_on_google_play?
            return { error: MessageService::Payment.t(MessageService::Payment::GOOGLE_PLAY_NOT_SUPPORTED) }
          end
        when PaymentConstants::Provider::APP_STORE
          unless product.available_on_app_store?
            return { error: MessageService::Payment.t(MessageService::Payment::APP_STORE_NOT_SUPPORTED) }
          end
        end

        nil
      end

      def cross_provider_subscription_expiry_floor(user:, product:, provider:)
        return nil unless product.recurring?

        user.subscriptions
            .active_or_trialing
            .where(product_id: product.id)
            .where.not(provider: provider)
            .maximum(:current_period_end)
      end

      def preserve_cross_provider_access_floor(user:, product:, access:, expiry_floor:)
        return access unless access.present? && expiry_floor.present?
        return access if access.expires_at.nil? || access.expires_at >= expiry_floor

        AccessService.grant(
          user_id: user.id,
          product_id: product.id,
          expires_at: expiry_floor
        )
      end
    end
  end
end
