# frozen_string_literal: true

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"
require "jwt"

# app/services/payment/providers/google_play.rb
module Payment
  module Providers
    class GooglePlay < Base
      LOG_PREFIX = "[GooglePlay]".freeze
      API_BASE_URL = "https://androidpublisher.googleapis.com/androidpublisher/v3".freeze
      OAUTH_SCOPE = "https://www.googleapis.com/auth/androidpublisher".freeze
      DEFAULT_TOKEN_URI = "https://oauth2.googleapis.com/token".freeze
      GOOGLE_JWKS_URL = "https://www.googleapis.com/oauth2/v3/certs".freeze
      GOOGLE_ISSUERS = [ "https://accounts.google.com", "accounts.google.com" ].freeze
      OAUTH_CACHE_KEY = "payment:google_play:oauth_access_token:v1".freeze
      JWKS_CACHE_KEY = "payment:google_play:oidc_jwks:v1".freeze
      HTTP_OPEN_TIMEOUT = 10
      HTTP_READ_TIMEOUT = 15

      def verify_purchase(
        user:,
        product:,
        receipt_data: nil,
        transaction_id: nil,
        purchase_token: nil,
        package_name: nil
      )
        token = purchase_token.to_s.strip.presence || receipt_data.to_s.strip.presence
        if token.blank?
          raise Error::Verification, "Missing Google Play purchase token"
        end

        resolved_package = package_name.to_s.strip.presence || configured_package_name
        if resolved_package != configured_package_name
          raise Error::Verification, "Google Play package name mismatch"
        end

        if product.recurring?
          verify_subscription(
            user: user,
            product: product,
            purchase_token: token,
            package_name: resolved_package
          )
        else
          verify_one_time_purchase(
            user: user,
            product: product,
            purchase_token: token,
            package_name: resolved_package,
            expected_order_id: transaction_id.to_s.strip.presence
          )
        end
      end

      def supported_webhook_event?(event_type)
        PaymentConstants::GooglePlayNotificationType::ALL.include?(event_type.to_s.upcase)
      end

      def verify_webhook(payload, authorization_header = nil)
        parsed_payload = parse_webhook_payload(payload)
        message = parsed_payload["message"]
        unless message.is_a?(Hash) && message["data"].present? && message["messageId"].present?
          raise Error::Signature, "Invalid Google Play Pub/Sub message envelope"
        end

        verify_pubsub_oidc_token!(authorization_header)

        rtdn_data = decode_rtdn_message!(message["data"], error_class: Error::Signature)
        package_name = rtdn_data["packageName"].to_s.strip
        if package_name.blank? || package_name != configured_package_name
          raise Error::Signature, "Google Play RTDN package name mismatch"
        end

        event_type = resolve_rtdn_event_type(rtdn_data)
        if event_type.blank?
          raise Error::Signature, "Unsupported Google Play RTDN notification format"
        end

        {
          event_id: message["messageId"].to_s.strip,
          event_type: event_type,
          livemode: Rails.env.production?,
          payload: parsed_payload
        }
      end

      def process_webhook(event_payload)
        unless event_payload.is_a?(Hash)
          raise Error, "Google Play webhook payload must be a Hash"
        end

        data_encoded = event_payload.dig("message", "data").to_s.strip
        return { processed: false } if data_encoded.blank?

        rtdn_data = decode_rtdn_message!(data_encoded, error_class: Error)
        package_name = rtdn_data["packageName"].to_s.strip
        if package_name.present? && package_name != configured_package_name
          raise Error::Signature, "Google Play RTDN package name mismatch"
        end

        event_type = resolve_rtdn_event_type(rtdn_data)

        if rtdn_data["testNotification"].present?
          Rails.logger.info("#{LOG_PREFIX} Processed test notification")
          return { processed: true, notification_type: PaymentConstants::GooglePlayNotificationType::TEST }
        end

        if rtdn_data["subscriptionNotification"].is_a?(Hash)
          handle_subscription_rtdn(
            notification: rtdn_data["subscriptionNotification"],
            event_type: event_type,
            package_name: package_name.presence || configured_package_name
          )
        elsif rtdn_data["oneTimeProductNotification"].is_a?(Hash)
          handle_one_time_rtdn(
            notification: rtdn_data["oneTimeProductNotification"],
            event_type: event_type,
            package_name: package_name.presence || configured_package_name
          )
        end

        Rails.logger.info("#{LOG_PREFIX} Processed notification type=#{event_type}")
        { processed: true, notification_type: event_type }
      end

      private

      def configured_package_name
        AppConfig::GOOGLE_PLAY_PACKAGE_NAME.to_s.strip
      end

      def verify_one_time_purchase(user:, product:, purchase_token:, package_name:, expected_order_id:)
        api_data = fetch_product_purchase(
          package_name: package_name,
          product_id: product.google_play_product_id,
          purchase_token: purchase_token
        )

        purchase_state = api_data["purchaseState"]
        unless purchase_state.to_i == 0 && !purchase_state.nil?
          raise Error::Verification, "Google Play purchase is not completed (purchaseState=#{purchase_state.inspect})"
        end

        api_product_id = api_data["productId"].to_s.strip
        if api_product_id.present? && api_product_id != product.google_play_product_id
          raise Error::Verification, "Google Play product ID mismatch"
        end

        order_id = api_data["orderId"].to_s.strip
        if order_id.blank?
          raise Error::Verification, "Google Play purchase response is missing orderId"
        end

        if expected_order_id.present? && order_id != expected_order_id
          raise Error::Verification, "Google Play order ID mismatch"
        end

        unit_amount, currency = resolve_one_time_amount_and_currency(api_data, product)
        paid_at = parse_epoch_ms(api_data["purchaseTimeMillis"]) || Time.current

        purchase = nil
        access = nil
        new_record = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            existing_by_token = find_purchase_by_token(purchase_token, lock: true)
            if existing_by_token.present?
              if existing_by_token.user_id != user.id
                raise Error::Verification, "Google Play purchase token already belongs to another account"
              end
              if existing_by_token.provider_payment_id != order_id
                raise Error::Verification, "Google Play purchase token has already been redeemed"
              end
            end

            existing_by_order = Payment::Purchase.lock.find_by(
              provider: PaymentConstants::Provider::GOOGLE_PLAY,
              provider_payment_id: order_id
            )
            if existing_by_order.present? && existing_by_order.user_id != user.id
              raise Error::Verification, "Google Play order already belongs to another account"
            end

            existing_purchase = existing_by_order || existing_by_token

            if existing_purchase&.refunded?
              raise Error::Verification, "Google Play purchase has been refunded"
            end

            if existing_purchase&.succeeded?
              purchase = existing_purchase
              access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: nil)
            else
              purchase = existing_purchase || Payment::Purchase.new(
                provider: PaymentConstants::Provider::GOOGLE_PLAY,
                provider_payment_id: order_id
              )
              new_record = purchase.new_record?

              purchase.assign_attributes(
                user: user,
                product: product,
                unit_amount: unit_amount,
                currency: currency,
                status: PaymentConstants::PurchaseStatus::SUCCEEDED,
                payment_method_type: PaymentConstants::Provider::GOOGLE_PLAY,
                payment_method_details: {
                  "order_id" => order_id,
                  "purchase_token" => purchase_token,
                  "package_name" => package_name
                }.compact,
                amount_received: unit_amount,
                paid_at: paid_at,
                metadata: {
                  "order_id" => order_id
                }
              )
              purchase.save!
              access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: nil)
            end
          end
        end

        if api_data["acknowledgementState"].to_i == 0 && !product.consumable?
          acknowledge_product_purchase(
            package_name: package_name,
            product_id: product.google_play_product_id,
            purchase_token: purchase_token
          )
        end

        if new_record
          NotificationService::Center.payment_success(user, product, purchase) rescue nil
        end

        Rails.logger.info("#{LOG_PREFIX} Verified one-time purchase: #{order_id} for user #{user.id}")
        { verified: true, purchase: purchase, access: access }
      end

      def verify_subscription(user:, product:, purchase_token:, package_name:)
        api_data = fetch_subscription_v2(
          package_name: package_name,
          purchase_token: purchase_token
        )

        line_item = find_matching_line_item(api_data, product.google_play_product_id)
        if line_item.nil?
          raise Error::Verification, "Google Play subscription product ID mismatch"
        end

        period_end = parse_subscription_expiry(line_item, api_data)
        if period_end.nil?
          raise Error::Verification, "Google Play subscription is missing expiryTime"
        end

        sub_state = api_data["subscriptionState"].to_s.strip
        validate_active_subscription_state!(sub_state, period_end)

        latest_order_id = api_data["latestOrderId"].to_s.strip
        if latest_order_id.blank?
          raise Error::Verification, "Google Play subscription response is missing latestOrderId"
        end

        subscription_id = base_order_id(latest_order_id)
        period_start = parse_iso_or_epoch_time(api_data["startTime"]) || Time.current
        unit_amount, currency = resolve_subscription_amount_and_currency(line_item, product)
        cancel_at_period_end = sub_state == PaymentConstants::GooglePlaySubscriptionState::CANCELED ||
                               line_item.dig("autoRenewingPlan", "autoRenewEnabled") == false
        mapped_status = sub_state == PaymentConstants::GooglePlaySubscriptionState::IN_GRACE_PERIOD ?
          PaymentConstants::SubscriptionStatus::PAST_DUE :
          PaymentConstants::SubscriptionStatus::ACTIVE

        subscription = nil
        access = nil
        new_record = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            existing_by_token = find_subscription_by_token(purchase_token, lock: true)
            if existing_by_token.present? && existing_by_token.user_id != user.id
              raise Error::Verification, "Google Play purchase token already belongs to another account"
            end

            existing_by_id = Payment::Subscription.lock.find_by(
              provider: PaymentConstants::Provider::GOOGLE_PLAY,
              provider_subscription_id: subscription_id
            )
            if existing_by_id.present? && existing_by_id.user_id != user.id
              raise Error::Verification, "Google Play subscription already belongs to another account"
            end

            subscription = existing_by_id || existing_by_token || Payment::Subscription.new(
              provider: PaymentConstants::Provider::GOOGLE_PLAY,
              provider_subscription_id: subscription_id
            )
            new_record = subscription.new_record?

            subscription.assign_attributes(
              user: user,
              product: product,
              unit_amount: unit_amount,
              currency: currency,
              quantity: 1,
              interval: product.interval,
              interval_count: 1,
              status: mapped_status,
              started_at: subscription.started_at || period_start,
              current_period_start: period_start,
              current_period_end: period_end,
              cancel_at_period_end: cancel_at_period_end,
              cancel_at: cancel_at_period_end ? period_end : nil,
              canceled_at: cancel_at_period_end ? (subscription.canceled_at || Time.current) : nil,
              ended_at: nil,
              payment_method_type: PaymentConstants::Provider::GOOGLE_PLAY,
              payment_method_details: {
                "order_id" => latest_order_id,
                "purchase_token" => purchase_token,
                "package_name" => package_name
              }.compact,
              metadata: {}
            )
            subscription.save!
            access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: period_end)
          end
        end

        if api_data["acknowledgementState"] == "ACKNOWLEDGEMENT_STATE_PENDING"
          acknowledge_subscription(
            package_name: package_name,
            subscription_id: product.google_play_product_id,
            purchase_token: purchase_token
          )
        end

        if new_record
          NotificationService::Center.subscription_created(user, product, subscription) rescue nil
        end

        Rails.logger.info("#{LOG_PREFIX} Verified subscription: #{subscription_id} for user #{user.id}")
        { verified: true, subscription: subscription, access: access }
      end

      def handle_subscription_rtdn(notification:, event_type:, package_name:)
        purchase_token = notification["purchaseToken"].to_s.strip
        return if purchase_token.blank?

        api_data = fetch_subscription_v2(
          package_name: package_name,
          purchase_token: purchase_token
        )

        line_item = Array(api_data["lineItems"]).first || {}
        latest_order_id = api_data["latestOrderId"].to_s.strip
        subscription_key = latest_order_id.present? ? base_order_id(latest_order_id) : nil

        existing = find_subscription_for_rtdn(
          subscription_key: subscription_key,
          purchase_token: purchase_token,
          linked_purchase_token: api_data["linkedPurchaseToken"].to_s.strip.presence
        )

        user, product = resolve_subscription_rtdn_entities(
          api_data: api_data,
          line_item: line_item,
          notification: notification,
          existing: existing
        )
        return unless user && product

        period_end = parse_subscription_expiry(line_item, api_data) || product.interval_in_duration.from_now
        period_start = parse_iso_or_epoch_time(api_data["startTime"]) || Time.current
        unit_amount, currency = resolve_subscription_amount_and_currency(line_item, product)

        case event_type
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_PURCHASED,
             PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RENEWED,
             PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RECOVERED,
             PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RESTARTED,
             PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_DEFERRED
          apply_rtdn_subscription_active(
            existing: existing,
            subscription_key: subscription_key || purchase_token,
            latest_order_id: latest_order_id.presence,
            purchase_token: purchase_token,
            package_name: package_name,
            user: user,
            product: product,
            unit_amount: unit_amount,
            currency: currency,
            period_start: period_start,
            period_end: period_end,
            event_type: event_type
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_CANCELED
          apply_rtdn_subscription_canceled(
            subscription: existing,
            period_end: period_end
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_EXPIRED
          apply_rtdn_subscription_ended(
            subscription: existing,
            ended_at: period_end,
            reason: "expired"
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_REVOKED
          apply_rtdn_subscription_ended(
            subscription: existing,
            ended_at: Time.current,
            reason: "revoked"
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_ON_HOLD
          apply_rtdn_billing_failure(
            subscription: existing,
            in_grace_period: false,
            period_end: period_end
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_IN_GRACE_PERIOD
          apply_rtdn_billing_failure(
            subscription: existing,
            in_grace_period: true,
            period_end: period_end
          )
        when PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_PAUSED
          apply_rtdn_subscription_paused(subscription: existing)
        end
      end

      def apply_rtdn_subscription_active(
        existing:,
        subscription_key:,
        latest_order_id:,
        purchase_token:,
        package_name:,
        user:,
        product:,
        unit_amount:,
        currency:,
        period_start:,
        period_end:,
        event_type:
      )
        subscription = nil
        new_record = false
        resumed = false
        ownership_mismatch = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            subscription = if existing.present?
              existing.lock!
              existing
            else
              Payment::Subscription.lock.find_by(
                provider: PaymentConstants::Provider::GOOGLE_PLAY,
                provider_subscription_id: subscription_key
              )
            end

            if subscription.present? && subscription.user_id != user.id
              Rails.logger.warn(
                "#{LOG_PREFIX} Ignored RTDN subscription #{subscription_key}: " \
                "belongs to user=#{subscription.user_id}, payload user=#{user.id}"
              )
              ownership_mismatch = true
              next
            end

            subscription ||= Payment::Subscription.new(
              provider: PaymentConstants::Provider::GOOGLE_PLAY,
              provider_subscription_id: subscription_key
            )
            new_record = subscription.new_record?
            resumed = !new_record && (
              subscription.past_due? ||
              subscription.canceled? ||
              subscription.cancel_at_period_end? ||
              event_type == PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RESTARTED ||
              event_type == PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RECOVERED
            )

            subscription.assign_attributes(
              user: user,
              product: product,
              unit_amount: unit_amount,
              currency: currency,
              quantity: 1,
              interval: product.interval || PaymentConstants::BillingInterval::MONTH,
              interval_count: 1,
              status: PaymentConstants::SubscriptionStatus::ACTIVE,
              started_at: subscription.started_at || period_start,
              current_period_start: period_start,
              current_period_end: period_end,
              cancel_at_period_end: false,
              cancel_at: nil,
              canceled_at: nil,
              ended_at: nil,
              payment_method_type: PaymentConstants::Provider::GOOGLE_PLAY,
              payment_method_details: {
                "order_id" => latest_order_id,
                "purchase_token" => purchase_token,
                "package_name" => package_name
              }.compact,
              metadata: {}
            )
            subscription.save!
            AccessService.grant(user_id: user.id, product_id: product.id, expires_at: period_end)
          end
        end

        return if ownership_mismatch

        if new_record
          NotificationService::Center.subscription_created(user, product, subscription) rescue nil
        elsif resumed
          NotificationService::Center.subscription_resumed(user, product, subscription) rescue nil
        end
      end

      def apply_rtdn_subscription_canceled(subscription:, period_end:)
        return unless subscription

        ended_now = period_end <= Time.current

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(
            status: ended_now ? PaymentConstants::SubscriptionStatus::CANCELED : PaymentConstants::SubscriptionStatus::ACTIVE,
            current_period_end: period_end,
            cancel_at_period_end: !ended_now,
            cancel_at: ended_now ? nil : period_end,
            canceled_at: subscription.canceled_at || Time.current,
            ended_at: ended_now ? period_end : nil,
            metadata: { "cancel_reason" => "user_canceled" }
          )
          if ended_now
            AccessService.revoke_if_unentitled(
              user_id: subscription.user_id,
              product_id: subscription.product_id,
              excluding_subscription_id: subscription.id
            )
          end
        end

        NotificationService::Center.subscription_canceled(subscription.user, subscription.product, subscription) rescue nil
      end

      def apply_rtdn_subscription_ended(subscription:, ended_at:, reason:)
        return unless subscription

        already_canceled = subscription.canceled?

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(
            status: PaymentConstants::SubscriptionStatus::CANCELED,
            cancel_at_period_end: false,
            cancel_at: nil,
            canceled_at: subscription.canceled_at || ended_at,
            ended_at: ended_at,
            metadata: { "cancel_reason" => reason }
          )
          AccessService.revoke_if_unentitled(
            user_id: subscription.user_id,
            product_id: subscription.product_id,
            excluding_subscription_id: subscription.id
          )
        end

        if !already_canceled || reason == "revoked"
          NotificationService::Center.subscription_canceled(subscription.user, subscription.product, subscription) rescue nil
        end
      end

      def apply_rtdn_billing_failure(subscription:, in_grace_period:, period_end:)
        return unless subscription

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(
            status: PaymentConstants::SubscriptionStatus::PAST_DUE,
            current_period_end: period_end
          )

          if in_grace_period && period_end > Time.current
            AccessService.grant(
              user_id: subscription.user_id,
              product_id: subscription.product_id,
              expires_at: period_end
            )
          else
            AccessService.revoke_if_unentitled(
              user_id: subscription.user_id,
              product_id: subscription.product_id,
              excluding_subscription_id: subscription.id
            )
          end
        end

        NotificationService::Center.payment_failed(subscription.user, subscription.product, subscription) rescue nil
      end

      def apply_rtdn_subscription_paused(subscription:)
        return unless subscription

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(status: PaymentConstants::SubscriptionStatus::PAUSED)
          AccessService.revoke_if_unentitled(
            user_id: subscription.user_id,
            product_id: subscription.product_id,
            excluding_subscription_id: subscription.id
          )
        end
      end

      def handle_one_time_rtdn(notification:, event_type:, package_name:)
        purchase_token = notification["purchaseToken"].to_s.strip
        sku = notification["sku"].to_s.strip
        return if purchase_token.blank?

        case event_type
        when PaymentConstants::GooglePlayNotificationType::ONE_TIME_PRODUCT_CANCELED
          purchase = find_purchase_by_token(purchase_token)
          return unless purchase

          ActiveRecord::Base.transaction do
            purchase.user.lock!
            purchase.lock!
            purchase.update!(
              status: PaymentConstants::PurchaseStatus::CANCELED,
              refunded_at: Time.current,
              canceled_at: Time.current,
              amount_received: 0
            )
            AccessService.revoke_if_unentitled(
              user_id: purchase.user_id,
              product_id: purchase.product_id,
              excluding_purchase_id: purchase.id
            )
          end
        when PaymentConstants::GooglePlayNotificationType::ONE_TIME_PRODUCT_PURCHASED
          return if sku.blank?

          product = Payment::Product.find_by(google_play_product_id: sku)
          return unless product

          api_data = fetch_product_purchase(
            package_name: package_name,
            product_id: sku,
            purchase_token: purchase_token
          )
          return unless api_data["purchaseState"].to_i == 0

          existing = find_purchase_by_token(purchase_token)
          user = existing&.user || User.find_by(id: api_data["obfuscatedExternalAccountId"].to_s.strip)
          return unless user

          order_id = api_data["orderId"].to_s.strip
          return if order_id.blank?

          unit_amount, currency = resolve_one_time_amount_and_currency(api_data, product)
          paid_at = parse_epoch_ms(api_data["purchaseTimeMillis"]) || Time.current
          purchase = nil
          new_record = false
          skip_fulfillment = false

          with_record_not_unique_retry do
            ActiveRecord::Base.transaction do
              user.lock!
              purchase = Payment::Purchase.lock.find_by(
                provider: PaymentConstants::Provider::GOOGLE_PLAY,
                provider_payment_id: order_id
              )

              if purchase.present? && purchase.user_id != user.id
                Rails.logger.warn(
                  "#{LOG_PREFIX} Ignored one-time RTDN #{order_id}: " \
                  "belongs to user=#{purchase.user_id}, payload user=#{user.id}"
                )
                skip_fulfillment = true
                next
              end

              if purchase&.refunded?
                Rails.logger.warn("#{LOG_PREFIX} Ignored one-time RTDN for refunded purchase #{order_id}")
                skip_fulfillment = true
                next
              end

              purchase ||= Payment::Purchase.new(
                provider: PaymentConstants::Provider::GOOGLE_PLAY,
                provider_payment_id: order_id
              )
              new_record = purchase.new_record?
              purchase.assign_attributes(
                user: user,
                product: product,
                unit_amount: unit_amount,
                currency: currency,
                status: PaymentConstants::PurchaseStatus::SUCCEEDED,
                payment_method_type: PaymentConstants::Provider::GOOGLE_PLAY,
                payment_method_details: {
                  "order_id" => order_id,
                  "purchase_token" => purchase_token,
                  "package_name" => package_name
                }.compact,
                amount_received: unit_amount,
                paid_at: paid_at,
                metadata: { "order_id" => order_id }
              )
              purchase.save!
              AccessService.grant(user_id: user.id, product_id: product.id, expires_at: nil)
            end
          end

          return if skip_fulfillment

          if new_record
            NotificationService::Center.payment_success(user, product, purchase) rescue nil
          end
        end
      end

      def fetch_product_purchase(package_name:, product_id:, purchase_token:)
        url = "#{API_BASE_URL}/applications/#{URI.encode_www_form_component(package_name)}" \
              "/purchases/products/#{URI.encode_www_form_component(product_id)}" \
              "/tokens/#{URI.encode_www_form_component(purchase_token)}"
        api_get_json!(url)
      end

      def fetch_subscription_v2(package_name:, purchase_token:)
        url = "#{API_BASE_URL}/applications/#{URI.encode_www_form_component(package_name)}" \
              "/purchases/subscriptionsv2/tokens/#{URI.encode_www_form_component(purchase_token)}"
        api_get_json!(url)
      end

      def acknowledge_product_purchase(package_name:, product_id:, purchase_token:)
        url = "#{API_BASE_URL}/applications/#{URI.encode_www_form_component(package_name)}" \
              "/purchases/products/#{URI.encode_www_form_component(product_id)}" \
              "/tokens/#{URI.encode_www_form_component(purchase_token)}:acknowledge"
        api_post_json(url, {})
      rescue StandardError => error
        Rails.logger.warn("#{LOG_PREFIX} Product acknowledgment failed: #{error.message}")
      end

      def acknowledge_subscription(package_name:, subscription_id:, purchase_token:)
        url = "#{API_BASE_URL}/applications/#{URI.encode_www_form_component(package_name)}" \
              "/purchases/subscriptions/#{URI.encode_www_form_component(subscription_id)}" \
              "/tokens/#{URI.encode_www_form_component(purchase_token)}:acknowledge"
        api_post_json(url, {})
      rescue StandardError => error
        Rails.logger.warn("#{LOG_PREFIX} Subscription acknowledgment failed: #{error.message}")
      end

      def api_get_json!(url)
        uri = URI.parse(url)
        request = Net::HTTP::Get.new(uri)
        request["Authorization"] = "Bearer #{fetch_access_token!}"
        request["Accept"] = "application/json"

        response = perform_http_request(uri, request)
        handle_api_response!(response)
      end

      def api_post_json(url, body)
        uri = URI.parse(url)
        request = Net::HTTP::Post.new(uri)
        request["Authorization"] = "Bearer #{fetch_access_token!}"
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)

        perform_http_request(uri, request)
      end

      def handle_api_response!(response)
        code = response.code.to_i
        if code == 200
          JSON.parse(response.body.to_s)
        elsif code == 429 || code >= 500
          raise Error::Transient, "Google Play Developer API temporary error (HTTP #{code})"
        else
          message = extract_google_error_message(response.body)
          raise Error::Verification, "Google Play Developer API rejected purchase (HTTP #{code}): #{message}"
        end
      rescue JSON::ParserError => error
        raise Error::Verification, "Invalid Google Play Developer API response: #{error.message}"
      end

      def extract_google_error_message(body)
        parsed = JSON.parse(body.to_s)
        parsed.dig("error", "message").presence || body.to_s.truncate(200)
      rescue JSON::ParserError
        body.to_s.truncate(200)
      end

      def fetch_access_token!
        cached = Rails.cache.read(OAUTH_CACHE_KEY)
        return cached if cached.present?

        credentials = load_service_account_credentials!
        token_uri = credentials["token_uri"].presence || DEFAULT_TOKEN_URI
        now = Time.current.to_i
        private_key = OpenSSL::PKey::RSA.new(credentials["private_key"])

        assertion = JWT.encode(
          {
            iss: credentials["client_email"],
            scope: OAUTH_SCOPE,
            aud: token_uri,
            iat: now,
            exp: now + 3600
          },
          private_key,
          "RS256"
        )

        uri = URI.parse(token_uri)
        request = Net::HTTP::Post.new(uri)
        request["Content-Type"] = "application/x-www-form-urlencoded"
        request.body = URI.encode_www_form(
          grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
          assertion: assertion
        )

        response = perform_http_request(uri, request)
        code = response.code.to_i
        if code == 429 || code >= 500
          raise Error::Transient, "Google OAuth token exchange temporary error (HTTP #{code})"
        end
        unless code == 200
          raise Error::Verification, "Google Play OAuth authentication failed (HTTP #{code})"
        end

        parsed = JSON.parse(response.body.to_s)
        access_token = parsed["access_token"].to_s.strip
        if access_token.blank?
          raise Error::Verification, "Google OAuth response is missing access_token"
        end

        ttl = [ parsed["expires_in"].to_i - 60, 60 ].max
        Rails.cache.write(OAUTH_CACHE_KEY, access_token, expires_in: ttl.seconds)
        access_token
      rescue OpenSSL::PKey::RSAError, JSON::ParserError => error
        raise Error::Verification, "Invalid Google Play service account configuration: #{error.message}"
      end

      def load_service_account_credentials!
        raw = AppConfig::GOOGLE_PLAY_SERVICE_ACCOUNT_JSON.to_s.strip
        if raw.blank?
          raise Error::Verification, "Google Play service account is not configured"
        end

        json_str = File.exist?(raw) ? File.read(raw) : raw
        creds = JSON.parse(json_str)
        unless creds.is_a?(Hash) && creds["client_email"].present? && creds["private_key"].present?
          raise Error::Verification, "Google Play service account JSON is missing client_email or private_key"
        end

        creds
      rescue JSON::ParserError => error
        raise Error::Verification, "Invalid Google Play service account JSON: #{error.message}"
      end

      def verify_pubsub_oidc_token!(authorization_header)
        header_value = authorization_header.to_s.strip
        match = header_value.match(/\ABearer\s+(\S+)\z/i)
        if match.nil?
          raise Error::Signature, "Missing Google Pub/Sub Bearer authorization token"
        end

        token = match[1]
        expected_audience = AppConfig::GOOGLE_PLAY_PUBSUB_AUDIENCE.presence ||
                            AppConfig.server_url("/webhooks/google_play")

        claims, = JWT.decode(
          token,
          nil,
          true,
          algorithms: [ "RS256" ],
          jwks: fetch_google_oidc_jwks!,
          verify_iss: true,
          iss: GOOGLE_ISSUERS,
          verify_aud: expected_audience.present?,
          aud: expected_audience
        )

        unless claims["email_verified"] == true
          raise Error::Signature, "Google Pub/Sub OIDC token email is not verified"
        end

        expected_email = AppConfig::GOOGLE_PLAY_PUBSUB_SERVICE_ACCOUNT_EMAIL.to_s.strip
        if expected_email.present? && claims["email"].to_s.strip != expected_email
          raise Error::Signature, "Google Pub/Sub OIDC token service account mismatch"
        end

        claims
      rescue JWT::DecodeError => error
        raise Error::Signature, "Invalid Google Pub/Sub OIDC token: #{error.message}"
      end

      def fetch_google_oidc_jwks!
        cached = Rails.cache.read(JWKS_CACHE_KEY)
        return cached if cached.is_a?(Hash) && cached["keys"].present?

        uri = URI.parse(GOOGLE_JWKS_URL)
        request = Net::HTTP::Get.new(uri)
        request["Accept"] = "application/json"
        response = perform_http_request(uri, request)

        unless response.code.to_i == 200
          raise Error::Signature, "Could not fetch Google OIDC public keys (HTTP #{response.code})"
        end

        jwks = JSON.parse(response.body.to_s)
        Rails.cache.write(JWKS_CACHE_KEY, jwks, expires_in: 1.hour)
        jwks
      rescue JSON::ParserError => error
        raise Error::Signature, "Invalid Google OIDC JWKS response: #{error.message}"
      end

      def perform_http_request(uri, request)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = HTTP_OPEN_TIMEOUT
        http.read_timeout = HTTP_READ_TIMEOUT
        http.request(request)
      end

      def parse_webhook_payload(payload)
        return payload if payload.is_a?(Hash)

        JSON.parse(payload.to_s)
      end

      def decode_rtdn_message!(encoded_data, error_class:)
        decoded_json = Base64.decode64(encoded_data.to_s)
        parsed = JSON.parse(decoded_json)
        unless parsed.is_a?(Hash)
          raise error_class, "Google Play RTDN message data must be a JSON object"
        end

        parsed
      rescue JSON::ParserError, ArgumentError => error
        raise error_class, "Invalid Google Play RTDN message data: #{error.message}"
      end

      def resolve_rtdn_event_type(rtdn_data)
        return PaymentConstants::GooglePlayNotificationType::TEST if rtdn_data["testNotification"].present?

        if rtdn_data["subscriptionNotification"].is_a?(Hash)
          raw_type = rtdn_data.dig("subscriptionNotification", "notificationType")
          return PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_NUMERIC_MAP[raw_type.to_i] || raw_type.to_s.upcase
        end

        if rtdn_data["oneTimeProductNotification"].is_a?(Hash)
          raw_type = rtdn_data.dig("oneTimeProductNotification", "notificationType")
          return PaymentConstants::GooglePlayNotificationType::ONE_TIME_NUMERIC_MAP[raw_type.to_i] || raw_type.to_s.upcase
        end

        nil
      end

      def find_purchase_by_token(purchase_token, lock: false)
        scope = Payment::Purchase
          .where(provider: PaymentConstants::Provider::GOOGLE_PLAY)
          .where("payment_method_details ->> 'purchase_token' = ?", purchase_token)
        scope = scope.lock if lock
        scope.first
      end

      def find_subscription_by_token(purchase_token, lock: false)
        scope = Payment::Subscription
          .where(provider: PaymentConstants::Provider::GOOGLE_PLAY)
          .where("payment_method_details ->> 'purchase_token' = ?", purchase_token)
        scope = scope.lock if lock
        scope.first
      end

      def find_subscription_for_rtdn(subscription_key:, purchase_token:, linked_purchase_token:)
        if subscription_key.present?
          found = Payment::Subscription.find_by(
            provider: PaymentConstants::Provider::GOOGLE_PLAY,
            provider_subscription_id: subscription_key
          )
          return found if found
        end

        found = find_subscription_by_token(purchase_token)
        return found if found

        find_subscription_by_token(linked_purchase_token) if linked_purchase_token.present?
      end

      def resolve_subscription_rtdn_entities(api_data:, line_item:, notification:, existing:)
        user = existing&.user
        if user.nil?
          external_user_id = api_data.dig("externalAccountIdentifiers", "obfuscatedExternalAccountId").to_s.strip
          user = User.find_by(id: external_user_id) if external_user_id.present?
        end

        product = existing&.product
        if product.nil?
          sku = line_item["productId"].to_s.strip.presence || notification["subscriptionId"].to_s.strip.presence
          product = Payment::Product.find_by(google_play_product_id: sku) if sku.present?
        end

        [ user, product ]
      end

      def find_matching_line_item(api_data, expected_product_id)
        Array(api_data["lineItems"]).find do |item|
          item.is_a?(Hash) && item["productId"].to_s.strip == expected_product_id
        end
      end

      def validate_active_subscription_state!(subscription_state, period_end)
        allowed_active = [
          PaymentConstants::GooglePlaySubscriptionState::ACTIVE,
          PaymentConstants::GooglePlaySubscriptionState::IN_GRACE_PERIOD
        ]

        if allowed_active.include?(subscription_state)
          raise Error::Verification, "Google Play subscription has expired" if period_end <= Time.current

          return
        end

        if subscription_state == PaymentConstants::GooglePlaySubscriptionState::CANCELED && period_end > Time.current
          return
        end

        raise Error::Verification, "Google Play subscription is not active (state=#{subscription_state.presence || 'unknown'})"
      end

      def base_order_id(order_id)
        order_id.to_s.sub(/\.\.\d+\z/, "")
      end

      def parse_subscription_expiry(line_item, api_data)
        parse_iso_or_epoch_time(line_item["expiryTime"]) ||
          parse_epoch_ms(line_item["expiryTimeMillis"]) ||
          parse_epoch_ms(api_data["expiryTimeMillis"])
      end

      def parse_iso_or_epoch_time(value)
        return nil if value.blank?
        return parse_epoch_ms(value) if value.is_a?(Integer) || value.to_s.match?(/\A\d{12,}\z/)

        Time.iso8601(value.to_s).utc
      rescue ArgumentError
        nil
      end

      def parse_epoch_ms(value)
        return nil if value.blank?

        Time.at(value.to_i / 1000.0).utc
      end

      def resolve_one_time_amount_and_currency(api_data, product)
        micros = api_data["priceAmountMicros"]
        currency = api_data["priceCurrencyCode"].to_s.strip.downcase

        if micros.present? && currency.match?(/\A[a-z]{3}\z/)
          parsed_micros = MoneyService.parse_strict_minor(micros)
          if parsed_micros && parsed_micros >= 0
            return [ MoneyService.from_micros(parsed_micros, currency), currency ]
          end
        end

        [ product.unit_amount, product.currency ]
      end

      def resolve_subscription_amount_and_currency(line_item, product)
        recurring_price = line_item.dig("autoRenewingPlan", "recurringPrice")
        return [ product.unit_amount, product.currency ] unless recurring_price.is_a?(Hash)

        currency = recurring_price["currencyCode"].to_s.strip.downcase
        return [ product.unit_amount, product.currency ] unless currency.match?(/\A[a-z]{3}\z/)

        raw_units = recurring_price["units"]
        raw_nanos = recurring_price["nanos"]
        return [ product.unit_amount, product.currency ] if raw_units.nil? && raw_nanos.nil?

        units = raw_units.nil? ? 0 : MoneyService.parse_strict_minor(raw_units)
        nanos = raw_nanos.nil? ? 0 : MoneyService.parse_strict_minor(raw_nanos)
        return [ product.unit_amount, product.currency ] if units.nil? || nanos.nil? || units.negative? || nanos.negative?

        minor_amount = MoneyService.from_units_and_nanos(units, nanos, currency)
        return [ product.unit_amount, product.currency ] if minor_amount.negative?

        [ minor_amount, currency ]
      end
    end
  end
end
