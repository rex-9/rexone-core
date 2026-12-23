# frozen_string_literal: true

require "base64"
require "json"
require "net/http"
require "openssl"
require "uri"
require "jwt"

# app/services/payment/providers/app_store.rb
module Payment
  module Providers
    class AppStore < Base
      LOG_PREFIX = "[AppStore]".freeze
      PRODUCTION_API_URL = "https://api.storekit.itunes.apple.com".freeze
      SANDBOX_API_URL = "https://api.storekit-sandbox.itunes.apple.com".freeze
      API_AUDIENCE = "appstoreconnect-v1".freeze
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
        raw_jws = receipt_data.to_s.strip.presence || purchase_token.to_s.strip.presence
        verified_transaction = resolve_verified_transaction(
          raw_jws: raw_jws,
          transaction_id: transaction_id.to_s.strip.presence
        )

        validate_transaction_claims!(
          transaction: verified_transaction,
          product: product,
          expected_transaction_id: transaction_id.to_s.strip.presence,
          expected_bundle_id: package_name.to_s.strip.presence
        )

        resolved_transaction_id = verified_transaction["transactionId"].to_s.strip
        resolved_original_id = verified_transaction["originalTransactionId"].to_s.strip.presence || resolved_transaction_id
        resolved_bundle_id = verified_transaction["bundleId"].to_s.strip

        if product.recurring?
          provision_subscription(
            user: user,
            product: product,
            transaction: verified_transaction,
            transaction_id: resolved_transaction_id,
            original_transaction_id: resolved_original_id,
            bundle_id: resolved_bundle_id
          )
        else
          provision_one_time_purchase(
            user: user,
            product: product,
            transaction: verified_transaction,
            transaction_id: resolved_transaction_id,
            original_transaction_id: resolved_original_id,
            bundle_id: resolved_bundle_id
          )
        end
      end

      def supported_webhook_event?(event_type)
        PaymentConstants::AppStoreNotificationType::ALL.include?(event_type.to_s.upcase)
      end

      def verify_webhook(payload, _signature = nil)
        parsed_payload = parse_webhook_payload(payload)
        signed_payload = parsed_payload["signedPayload"].to_s.strip
        if signed_payload.blank?
          raise Error::Signature, "Missing signedPayload in App Store notification"
        end

        decoded = verify_jws!(signed_payload, error_class: Error::Signature)
        notification_uuid = decoded["notificationUUID"].to_s.strip
        notification_type = decoded["notificationType"].to_s.strip.upcase
        if notification_uuid.blank? || notification_type.blank?
          raise Error::Signature, "App Store notification is missing notificationUUID or notificationType"
        end

        bundle_id = decoded.dig("data", "bundleId").to_s.strip
        if bundle_id.present? && bundle_id != configured_bundle_id
          raise Error::Signature, "App Store notification bundle ID mismatch"
        end

        {
          event_id: notification_uuid,
          event_type: notification_type,
          subtype: decoded["subtype"].to_s.strip.presence,
          livemode: decoded.dig("data", "environment").to_s == "Production",
          payload: parsed_payload
        }
      end

      def process_webhook(event_payload)
        unless event_payload.is_a?(Hash)
          raise Error, "App Store webhook payload must be a Hash"
        end

        signed_payload = event_payload["signedPayload"].to_s.strip
        if signed_payload.blank?
          raise Error::Signature, "Missing signedPayload in App Store webhook event"
        end

        decoded = verify_jws!(signed_payload, error_class: Error::Signature)
        notification_type = decoded["notificationType"].to_s.strip.upcase
        subtype = decoded["subtype"].to_s.strip.upcase.presence
        data = decoded["data"].is_a?(Hash) ? decoded["data"] : {}

        bundle_id = data["bundleId"].to_s.strip
        if bundle_id.present? && bundle_id != configured_bundle_id
          raise Error::Signature, "App Store webhook bundle ID mismatch"
        end

        transaction = verify_optional_jws(data["signedTransactionInfo"])
        renewal_info = verify_optional_jws(data["signedRenewalInfo"])

        dispatch_webhook_notification(
          notification_type: notification_type,
          subtype: subtype,
          transaction: transaction,
          renewal_info: renewal_info,
          bundle_id: bundle_id.presence || transaction["bundleId"].to_s.strip.presence
        )

        Rails.logger.info("#{LOG_PREFIX} Processed notification type=#{notification_type} subtype=#{subtype || 'none'}")
        { processed: true, notification_type: notification_type, subtype: subtype }
      end

      private

      def configured_bundle_id
        AppConfig::APPLE_APP_STORE_BUNDLE_ID.to_s.strip
      end

      def api_configured?
        AppConfig::APPLE_APP_STORE_ISSUER_ID.present? &&
          AppConfig::APPLE_APP_STORE_KEY_ID.present? &&
          AppConfig::APPLE_APP_STORE_PRIVATE_KEY.present?
      end

      def trusted_root_certificates
        nil
      end

      def resolve_verified_transaction(raw_jws:, transaction_id:)
        if raw_jws.present?
          verified_from_jws = verify_jws!(raw_jws, error_class: Error::Verification)
          tx_id = verified_from_jws["transactionId"].to_s.strip.presence || transaction_id
          return fetch_transaction_from_api(tx_id) if api_configured? && tx_id.present?

          return verified_from_jws
        end

        if transaction_id.present? && api_configured?
          return fetch_transaction_from_api(transaction_id)
        end

        raise Error::Verification, "Missing signed App Store JWS receipt or App Store Server API credentials"
      end

      def verify_optional_jws(token)
        return {} if token.to_s.strip.blank?

        verify_jws!(token.to_s.strip, error_class: Error::Signature)
      end

      def verify_jws!(jws_token, error_class: Error::Verification)
        parts = jws_token.to_s.split(".")
        if parts.length != 3 || parts.any?(&:empty?)
          raise error_class, "Malformed App Store JWS token"
        end

        header = decode_base64url_json!(parts[0], error_class: error_class)
        unless header["alg"] == "ES256"
          raise error_class, "Unsupported App Store JWS algorithm: #{header['alg'].inspect}"
        end

        x5c = header["x5c"]
        unless x5c.is_a?(Array) && x5c.any?
          raise error_class, "Missing x5c certificate chain in App Store JWS header"
        end

        certificates = x5c.map do |cert_b64|
          OpenSSL::X509::Certificate.new(Base64.strict_decode64(cert_b64.to_s))
        end

        verify_certificate_chain!(certificates, error_class: error_class)

        leaf_certificate = certificates.first
        decoded_payload, = JWT.decode(
          jws_token,
          leaf_certificate.public_key,
          true,
          algorithm: "ES256",
          verify_expiration: false
        )

        unless decoded_payload.is_a?(Hash)
          raise error_class, "App Store JWS payload must be a JSON object"
        end

        decoded_payload
      rescue error_class
        raise
      rescue JWT::DecodeError, OpenSSL::X509::CertificateError, OpenSSL::PKey::PKeyError, ArgumentError, JSON::ParserError => error
        raise error_class, "Invalid App Store JWS signature: #{error.message}"
      end

      def verify_certificate_chain!(certificates, error_class:)
        leaf = certificates.first
        chain = certificates[1..] || []
        custom_roots = trusted_root_certificates

        store = OpenSSL::X509::Store.new
        if custom_roots.present?
          Array(custom_roots).each { |root| store.add_cert(root) }
        else
          store.set_default_paths
        end

        context = OpenSSL::X509::StoreContext.new(store, leaf, chain)
        unless context.verify
          raise error_class, "Invalid App Store certificate chain: #{context.error_string}"
        end

        root_cert = context.chain&.last
        if custom_roots.blank? && !apple_root_certificate?(root_cert)
          raise error_class, "App Store JWS certificate chain is not anchored to an Apple Root CA"
        end
      end

      def apple_root_certificate?(certificate)
        return false unless certificate.is_a?(OpenSSL::X509::Certificate)

        subject_fields = certificate.subject.to_a.each_with_object({}) do |(key, value, _type), fields|
          fields[key] = value.to_s
        end

        subject_fields["O"] == "Apple Inc." && subject_fields["CN"].include?("Apple")
      end

      def decode_base64url_json!(segment, error_class:)
        padded = segment + ("=" * ((4 - segment.length % 4) % 4))
        parsed = JSON.parse(Base64.urlsafe_decode64(padded))
        unless parsed.is_a?(Hash)
          raise error_class, "Invalid App Store JWS header"
        end

        parsed
      end

      def parse_webhook_payload(payload)
        return payload if payload.is_a?(Hash)

        JSON.parse(payload.to_s)
      end

      def fetch_transaction_from_api(transaction_id)
        urls = if AppConfig::APPLE_APP_STORE_ENVIRONMENT.to_s.casecmp("production").zero?
          [ PRODUCTION_API_URL, SANDBOX_API_URL ]
        else
          [ SANDBOX_API_URL, PRODUCTION_API_URL ]
        end

        last_error = nil
        urls.each_with_index do |base_url, index|
          response = api_get_request(
            "#{base_url}/inApps/v1/transactions/#{URI.encode_www_form_component(transaction_id.to_s)}"
          )
          code = response.code.to_i

          if code == 200
            parsed = JSON.parse(response.body.to_s)
            signed_info = parsed["signedTransactionInfo"].to_s.strip
            if signed_info.blank?
              raise Error::Verification, "App Store Server API response is missing signedTransactionInfo"
            end

            return verify_jws!(signed_info, error_class: Error::Verification)
          elsif code == 404 && index.zero?
            last_error = "App Store transaction not found in primary environment"
            next
          elsif code == 429 || code >= 500
            raise Error::Transient, "App Store Server API temporary error (HTTP #{code})"
          else
            raise Error::Verification, "App Store Server API rejected transaction (HTTP #{code})"
          end
        end

        raise Error::Verification, last_error || "App Store transaction not found"
      rescue JSON::ParserError => error
        raise Error::Verification, "Invalid App Store Server API response: #{error.message}"
      end

      def api_get_request(url)
        uri = URI.parse(url)
        request = Net::HTTP::Get.new(uri)
        request["Authorization"] = "Bearer #{generate_api_jwt}"
        request["Accept"] = "application/json"

        perform_http_request(uri, request)
      end

      def perform_http_request(uri, request)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = HTTP_OPEN_TIMEOUT
        http.read_timeout = HTTP_READ_TIMEOUT
        http.request(request)
      end

      def generate_api_jwt
        now = Time.current.to_i
        private_key = OpenSSL::PKey::EC.new(normalize_pem_key(AppConfig::APPLE_APP_STORE_PRIVATE_KEY))
        headers = {
          alg: "ES256",
          kid: AppConfig::APPLE_APP_STORE_KEY_ID,
          typ: "JWT"
        }
        payload = {
          iss: AppConfig::APPLE_APP_STORE_ISSUER_ID,
          iat: now,
          exp: now + 300,
          aud: API_AUDIENCE,
          bid: configured_bundle_id
        }

        JWT.encode(payload, private_key, "ES256", headers)
      end

      def normalize_pem_key(raw_key)
        raw_key.to_s.gsub('\n', "\n").strip
      end

      def validate_transaction_claims!(transaction:, product:, expected_transaction_id:, expected_bundle_id:)
        tx_id = transaction["transactionId"].to_s.strip
        if tx_id.blank?
          raise Error::Verification, "App Store transaction is missing transactionId"
        end

        if expected_transaction_id.present? && tx_id != expected_transaction_id
          raise Error::Verification, "App Store transaction ID mismatch"
        end

        bundle_id = transaction["bundleId"].to_s.strip
        if bundle_id.blank? || bundle_id != configured_bundle_id
          raise Error::Verification, "App Store bundle ID mismatch"
        end

        if expected_bundle_id.present? && expected_bundle_id != configured_bundle_id
          raise Error::Verification, "App Store package bundle ID mismatch"
        end

        product_sku = transaction["productId"].to_s.strip
        if product_sku.blank? || product_sku != product.app_store_product_id
          raise Error::Verification, "App Store product ID mismatch"
        end

        if transaction["revocationDate"].present?
          raise Error::Verification, "App Store transaction has been revoked"
        end
      end

      def provision_one_time_purchase(user:, product:, transaction:, transaction_id:, original_transaction_id:, bundle_id:)
        unit_amount, currency = resolve_verified_amount_and_currency(transaction, product)
        paid_at = parse_epoch_ms(transaction["purchaseDate"]) || Time.current

        purchase = nil
        access = nil
        new_record = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            existing_purchase = Payment::Purchase.lock.find_by(
              provider: PaymentConstants::Provider::APP_STORE,
              provider_payment_id: transaction_id
            )

            if existing_purchase.present? && existing_purchase.user_id != user.id
              raise Error::Verification, "App Store transaction already belongs to another account"
            end

            if existing_purchase&.refunded?
              raise Error::Verification, "App Store transaction has been refunded"
            end

            if existing_purchase&.succeeded?
              purchase = existing_purchase
              access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: nil)
            else
              purchase = existing_purchase || Payment::Purchase.new(
                provider: PaymentConstants::Provider::APP_STORE,
                provider_payment_id: transaction_id
              )
              new_record = purchase.new_record?

              purchase.assign_attributes(
                user: user,
                product: product,
                unit_amount: unit_amount,
                currency: currency,
                status: PaymentConstants::PurchaseStatus::SUCCEEDED,
                payment_method_type: PaymentConstants::Provider::APP_STORE,
                payment_method_details: {
                  "transaction_id" => transaction_id,
                  "original_transaction_id" => original_transaction_id,
                  "bundle_id" => bundle_id
                }.compact,
                amount_received: unit_amount,
                paid_at: paid_at,
                metadata: {
                  "order_id" => transaction_id
                }
              )
              purchase.save!
              access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: nil)
            end
          end
        end

        if new_record
          NotificationService::Center.payment_success(user, product, purchase) rescue nil
        end

        Rails.logger.info("#{LOG_PREFIX} Verified one-time purchase: #{transaction_id} for user #{user.id}")
        { verified: true, purchase: purchase, access: access }
      end

      def provision_subscription(user:, product:, transaction:, transaction_id:, original_transaction_id:, bundle_id:)
        period_end = parse_epoch_ms(transaction["expiresDate"])
        if period_end.nil?
          raise Error::Verification, "App Store subscription transaction is missing expiresDate"
        end

        if period_end <= Time.current
          raise Error::Verification, "App Store subscription has expired"
        end

        period_start = parse_epoch_ms(transaction["purchaseDate"]) || Time.current
        started_at = parse_epoch_ms(transaction["originalPurchaseDate"]) || period_start
        unit_amount, currency = resolve_verified_amount_and_currency(transaction, product)

        subscription = nil
        access = nil
        new_record = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            subscription = Payment::Subscription.lock.find_by(
              provider: PaymentConstants::Provider::APP_STORE,
              provider_subscription_id: original_transaction_id
            )

            if subscription.present? && subscription.user_id != user.id
              raise Error::Verification, "App Store subscription already belongs to another account"
            end

            subscription ||= Payment::Subscription.new(
              provider: PaymentConstants::Provider::APP_STORE,
              provider_subscription_id: original_transaction_id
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
              status: PaymentConstants::SubscriptionStatus::ACTIVE,
              started_at: subscription.started_at || started_at,
              current_period_start: period_start,
              current_period_end: period_end,
              cancel_at_period_end: false,
              cancel_at: nil,
              canceled_at: nil,
              ended_at: nil,
              payment_method_type: PaymentConstants::Provider::APP_STORE,
              payment_method_details: {
                "transaction_id" => transaction_id,
                "original_transaction_id" => original_transaction_id,
                "bundle_id" => bundle_id
              }.compact,
              metadata: {}
            )
            subscription.save!
            access = AccessService.grant(user_id: user.id, product_id: product.id, expires_at: period_end)
          end
        end

        if new_record
          NotificationService::Center.subscription_created(user, product, subscription) rescue nil
        end

        Rails.logger.info("#{LOG_PREFIX} Verified subscription: #{original_transaction_id} for user #{user.id}")
        { verified: true, subscription: subscription, access: access }
      end

      def dispatch_webhook_notification(notification_type:, subtype:, transaction:, renewal_info:, bundle_id:)
        case notification_type
        when PaymentConstants::AppStoreNotificationType::SUBSCRIBED,
             PaymentConstants::AppStoreNotificationType::DID_RENEW,
             PaymentConstants::AppStoreNotificationType::OFFER_REDEEMED,
             PaymentConstants::AppStoreNotificationType::RENEWAL_EXTENDED
          handle_webhook_subscription_active(
            transaction: transaction,
            bundle_id: bundle_id,
            notification_type: notification_type,
            subtype: subtype
          )
        when PaymentConstants::AppStoreNotificationType::DID_CHANGE_RENEWAL_STATUS
          handle_webhook_renewal_status_change(
            transaction: transaction,
            renewal_info: renewal_info,
            subtype: subtype
          )
        when PaymentConstants::AppStoreNotificationType::EXPIRED
          handle_webhook_subscription_expired(transaction: transaction)
        when PaymentConstants::AppStoreNotificationType::DID_FAIL_TO_RENEW
          handle_webhook_billing_failure(
            transaction: transaction,
            renewal_info: renewal_info,
            in_grace_period: subtype == PaymentConstants::AppStoreSubtype::GRACE_PERIOD
          )
        when PaymentConstants::AppStoreNotificationType::GRACE_PERIOD_EXPIRED
          handle_webhook_billing_failure(
            transaction: transaction,
            renewal_info: renewal_info,
            in_grace_period: false
          )
        when PaymentConstants::AppStoreNotificationType::REFUND,
             PaymentConstants::AppStoreNotificationType::REVOKE
          handle_webhook_refund_or_revoke(
            transaction: transaction,
            reason: notification_type.downcase
          )
        when PaymentConstants::AppStoreNotificationType::TEST,
             PaymentConstants::AppStoreNotificationType::DID_CHANGE_RENEWAL_PREF,
             PaymentConstants::AppStoreNotificationType::PRICE_INCREASE,
             PaymentConstants::AppStoreNotificationType::REFUND_DECLINED,
             PaymentConstants::AppStoreNotificationType::CONSUMPTION_REQUEST
          Rails.logger.info("#{LOG_PREFIX} Acknowledged informational notification: #{notification_type}")
        end
      end

      def handle_webhook_subscription_active(transaction:, bundle_id:, notification_type:, subtype:)
        original_id = transaction["originalTransactionId"].to_s.strip.presence || transaction["transactionId"].to_s.strip
        return if original_id.blank?

        existing = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_id: original_id
        )
        user, product = resolve_webhook_user_and_product(transaction: transaction, existing_record: existing)
        return unless user && product

        period_start = parse_epoch_ms(transaction["purchaseDate"]) || Time.current
        period_end = parse_epoch_ms(transaction["expiresDate"]) || product.interval_in_duration.from_now
        started_at = parse_epoch_ms(transaction["originalPurchaseDate"]) || period_start
        unit_amount, currency = resolve_verified_amount_and_currency(transaction, product)

        subscription = nil
        new_record = false
        recovered = false
        ownership_mismatch = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            subscription = Payment::Subscription.lock.find_by(
              provider: PaymentConstants::Provider::APP_STORE,
              provider_subscription_id: original_id
            )

            if subscription.present? && subscription.user_id != user.id
              Rails.logger.warn(
                "#{LOG_PREFIX} Ignored webhook subscription #{original_id}: " \
                "belongs to user=#{subscription.user_id}, payload user=#{user.id}"
              )
              ownership_mismatch = true
              next
            end

            subscription ||= Payment::Subscription.new(
              provider: PaymentConstants::Provider::APP_STORE,
              provider_subscription_id: original_id
            )
            new_record = subscription.new_record?
            recovered = !new_record && (subscription.past_due? || subscription.canceled? || subtype == PaymentConstants::AppStoreSubtype::BILLING_RECOVERY)

            subscription.assign_attributes(
              user: user,
              product: product,
              unit_amount: unit_amount,
              currency: currency,
              quantity: 1,
              interval: product.interval || PaymentConstants::BillingInterval::MONTH,
              interval_count: 1,
              status: PaymentConstants::SubscriptionStatus::ACTIVE,
              started_at: subscription.started_at || started_at,
              current_period_start: period_start,
              current_period_end: period_end,
              cancel_at_period_end: false,
              cancel_at: nil,
              canceled_at: nil,
              ended_at: nil,
              payment_method_type: PaymentConstants::Provider::APP_STORE,
              payment_method_details: {
                "transaction_id" => transaction["transactionId"].to_s.strip.presence,
                "original_transaction_id" => original_id,
                "bundle_id" => bundle_id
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
        elsif recovered
          NotificationService::Center.subscription_resumed(user, product, subscription) rescue nil
        end
      end

      def handle_webhook_renewal_status_change(transaction:, renewal_info:, subtype:)
        original_id = transaction["originalTransactionId"].to_s.strip.presence ||
                      renewal_info["originalTransactionId"].to_s.strip.presence
        return if original_id.blank?

        subscription = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_id: original_id
        )
        return unless subscription

        auto_renew_disabled = subtype == PaymentConstants::AppStoreSubtype::AUTO_RENEW_DISABLED ||
                              renewal_info["autoRenewStatus"].to_s == "0"
        auto_renew_enabled = subtype == PaymentConstants::AppStoreSubtype::AUTO_RENEW_ENABLED ||
                             renewal_info["autoRenewStatus"].to_s == "1"

        if auto_renew_disabled
          ActiveRecord::Base.transaction do
            subscription.user.lock!
            subscription.lock!
            subscription.update!(
              cancel_at_period_end: true,
              cancel_at: subscription.current_period_end,
              canceled_at: Time.current,
              metadata: { "cancel_reason" => "auto_renew_disabled" }
            )
          end
          NotificationService::Center.subscription_canceled(subscription.user, subscription.product, subscription) rescue nil
        elsif auto_renew_enabled
          ActiveRecord::Base.transaction do
            subscription.user.lock!
            subscription.lock!
            subscription.update!(
              cancel_at_period_end: false,
              cancel_at: nil,
              canceled_at: nil,
              metadata: {}
            )
          end
          NotificationService::Center.subscription_resumed(subscription.user, subscription.product, subscription) rescue nil
        end
      end

      def handle_webhook_subscription_expired(transaction:)
        original_id = transaction["originalTransactionId"].to_s.strip.presence || transaction["transactionId"].to_s.strip
        return if original_id.blank?

        subscription = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_id: original_id
        )
        return unless subscription

        already_canceled = subscription.canceled?
        expired_at = parse_epoch_ms(transaction["expiresDate"]) || Time.current

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(
            status: PaymentConstants::SubscriptionStatus::CANCELED,
            cancel_at_period_end: false,
            canceled_at: subscription.canceled_at || expired_at,
            ended_at: expired_at,
            metadata: { "cancel_reason" => "expired" }
          )
          AccessService.revoke_if_unentitled(
            user_id: subscription.user_id,
            product_id: subscription.product_id,
            excluding_subscription_id: subscription.id
          )
        end

        unless already_canceled
          NotificationService::Center.subscription_canceled(subscription.user, subscription.product, subscription) rescue nil
        end
      end

      def handle_webhook_billing_failure(transaction:, renewal_info:, in_grace_period:)
        original_id = transaction["originalTransactionId"].to_s.strip.presence ||
                      renewal_info["originalTransactionId"].to_s.strip.presence
        return if original_id.blank?

        subscription = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_id: original_id
        )
        return unless subscription

        grace_expires_at = parse_epoch_ms(renewal_info["gracePeriodExpiresDate"])

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(status: PaymentConstants::SubscriptionStatus::PAST_DUE)

          if in_grace_period && grace_expires_at.present? && grace_expires_at > Time.current
            AccessService.grant(
              user_id: subscription.user_id,
              product_id: subscription.product_id,
              expires_at: grace_expires_at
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

      def handle_webhook_refund_or_revoke(transaction:, reason:)
        tx_id = transaction["transactionId"].to_s.strip
        original_id = transaction["originalTransactionId"].to_s.strip.presence || tx_id
        revocation_time = parse_epoch_ms(transaction["revocationDate"]) || Time.current

        subscription = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_id: original_id
        ) if original_id.present?

        if subscription.present?
          ActiveRecord::Base.transaction do
            subscription.user.lock!
            subscription.lock!
            subscription.update!(
              status: PaymentConstants::SubscriptionStatus::CANCELED,
              cancel_at_period_end: false,
              canceled_at: revocation_time,
              ended_at: revocation_time,
              metadata: { "cancel_reason" => reason }
            )
            AccessService.revoke_if_unentitled(
              user_id: subscription.user_id,
              product_id: subscription.product_id,
              excluding_subscription_id: subscription.id
            )
          end
          NotificationService::Center.subscription_canceled(subscription.user, subscription.product, subscription) rescue nil
          return
        end

        purchase = Payment::Purchase.find_by(
          provider: PaymentConstants::Provider::APP_STORE,
          provider_payment_id: tx_id
        ) if tx_id.present?

        return unless purchase

        ActiveRecord::Base.transaction do
          purchase.user.lock!
          purchase.lock!
          purchase.update!(
            status: PaymentConstants::PurchaseStatus::CANCELED,
            refunded_at: revocation_time,
            canceled_at: revocation_time,
            amount_received: 0
          )
          AccessService.revoke_if_unentitled(
            user_id: purchase.user_id,
            product_id: purchase.product_id,
            excluding_purchase_id: purchase.id
          )
        end
      end

      def resolve_webhook_user_and_product(transaction:, existing_record:)
        user = existing_record&.user
        if user.nil? && transaction["appAccountToken"].present?
          user = User.find_by(id: transaction["appAccountToken"].to_s.strip)
        end

        product = existing_record&.product
        if product.nil? && transaction["productId"].present?
          product = Payment::Product.find_by(app_store_product_id: transaction["productId"].to_s.strip)
        end

        [ user, product ]
      end

      def resolve_verified_amount_and_currency(transaction, product)
        raw_price = transaction["price"]
        raw_currency = transaction["currency"].to_s.strip.downcase

        if raw_price.present? && raw_currency.match?(/\A[a-z]{3}\z/)
          parsed_milliunits = MoneyService.parse_strict_minor(raw_price)
          if parsed_milliunits && parsed_milliunits >= 0
            return [ MoneyService.from_milliunits(parsed_milliunits, raw_currency), raw_currency ]
          end
        end

        [ product.unit_amount, product.currency ]
      end

      def parse_epoch_ms(value)
        return nil if value.blank?

        Time.at(value.to_i / 1000.0).utc
      end
    end
  end
end
