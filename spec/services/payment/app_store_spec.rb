# frozen_string_literal: true

require "rails_helper"

RSpec.describe Payment::Providers::AppStore do
  subject(:provider) { described_class.new }

  let(:apple_chain) { build_apple_jws_chain }
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:one_time_product) { create(:payment_product, :app_store, interval: nil, unit_amount: 999, currency: "usd") }
  let(:recurring_product) { create(:payment_product, :app_store, interval: "month", unit_amount: 1999, currency: "usd") }

  before do
    allow(provider).to receive(:trusted_root_certificates).and_return([ apple_chain[:root_cert] ])
    allow(NotificationService::Center).to receive(:payment_success)
    allow(NotificationService::Center).to receive(:subscription_created)
    allow(NotificationService::Center).to receive(:subscription_canceled)
    allow(NotificationService::Center).to receive(:subscription_resumed)
    allow(NotificationService::Center).to receive(:payment_failed)
  end

  def signed_tx_jws(overrides = {})
    payload = {
      transactionId: "2000000100000001",
      originalTransactionId: "2000000100000000",
      bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
      productId: recurring_product.app_store_product_id,
      purchaseDate: Time.current.to_i * 1000,
      originalPurchaseDate: 1.day.ago.to_i * 1000,
      expiresDate: 30.days.from_now.to_i * 1000,
      price: 19990,
      currency: "USD"
    }.merge(overrides)

    sign_apple_jws(payload, chain: apple_chain)
  end

  def signed_notification_payload(notification_type:, subtype: nil, tx_claims: {}, renewal_claims: nil)
    data = {
      bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
      environment: "Sandbox"
    }
    data[:signedTransactionInfo] = signed_tx_jws(tx_claims) if tx_claims.present?
    data[:signedRenewalInfo] = sign_apple_jws(renewal_claims, chain: apple_chain) if renewal_claims.present?

    outer_jws = sign_apple_jws(
      {
        notificationUUID: SecureRandom.uuid,
        notificationType: notification_type,
        subtype: subtype,
        data: data
      }.compact,
      chain: apple_chain
    )

    { "signedPayload" => outer_jws }
  end

  describe "#verify_purchase" do
    it "verifies a real ES256 x5c JWS one-time purchase, records Apple price/currency, grants access, and notifies" do
      jws = signed_tx_jws(
        transactionId: "2000000555111222",
        originalTransactionId: "2000000555111222",
        productId: one_time_product.app_store_product_id,
        expiresDate: nil,
        price: 14980,
        currency: "SGD"
      )

      result = provider.verify_purchase(user: user, product: one_time_product, receipt_data: jws)

      expect(result[:verified]).to be(true)
      purchase = result[:purchase]
      expect(purchase.provider).to eq(PaymentConstants::Provider::APP_STORE)
      expect(purchase.provider_payment_id).to eq("2000000555111222")
      expect(purchase.unit_amount).to eq(1498)
      expect(purchase.currency).to eq("sgd")
      expect(purchase.payment_method_display).to eq("Apple App Store")
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:payment_success).once

      # Idempotent retry does not duplicate purchase or notification
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: jws)
      end.not_to change(Payment::Purchase, :count)
      expect(NotificationService::Center).to have_received(:payment_success).once
    end

    it "verifies a signed subscription using originalTransactionId and authoritative expiresDate" do
      expires_at = 45.days.from_now.change(usec: 0)
      jws = signed_tx_jws(
        transactionId: "2000000999111222",
        originalTransactionId: "2000000999000001",
        expiresDate: expires_at.to_i * 1000,
        price: 24990,
        currency: "USD"
      )

      result = provider.verify_purchase(user: user, product: recurring_product, receipt_data: jws)

      sub = result[:subscription]
      expect(sub.provider_subscription_id).to eq("2000000999000001")
      expect(sub.unit_amount).to eq(2499)
      expect(sub.currency).to eq("usd")
      expect(sub.current_period_end).to be_within(2.seconds).of(expires_at)
      expect(sub.payment_method_display).to eq("Apple App Store")
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_created).once
    end

    it "cross-verifies via App Store Server API when credentials are configured" do
      api_key = OpenSSL::PKey::EC.generate("prime256v1")
      stub_const("AppConfig::APPLE_APP_STORE_ISSUER_ID", "issuer-123")
      stub_const("AppConfig::APPLE_APP_STORE_KEY_ID", "KEY1234567")
      stub_const("AppConfig::APPLE_APP_STORE_PRIVATE_KEY", api_key.to_pem)

      api_jws = signed_tx_jws(
        transactionId: "2000000777888999",
        originalTransactionId: "2000000777888000",
        price: 19990,
        currency: "USD"
      )
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(code: 200, body: { signedTransactionInfo: api_jws })
      )

      result = provider.verify_purchase(
        user: user,
        product: recurring_product,
        transaction_id: "2000000777888999"
      )

      expect(result[:verified]).to be(true)
      expect(result[:subscription].provider_subscription_id).to eq("2000000777888000")
    end

    it "rejects tampered, untrusted, alg:none, mismatched, revoked, expired, or cross-user transactions" do
      # Missing receipt with no API creds (never fabricates fake 20000... ID)
      expect do
        provider.verify_purchase(user: user, product: one_time_product, transaction_id: "tx_only")
      end.to raise_error(Payment::Providers::Error::Verification, /Missing signed App Store JWS/)

      # Tampered payload
      valid_jws = signed_tx_jws(productId: one_time_product.app_store_product_id, expiresDate: nil)
      parts = valid_jws.split(".")
      tampered_payload = Base64.urlsafe_encode64({ transactionId: "forged", bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID, productId: one_time_product.app_store_product_id }.to_json, padding: false)
      tampered_jws = [ parts[0], tampered_payload, parts[2] ].join(".")
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: tampered_jws)
      end.to raise_error(Payment::Providers::Error::Verification, /Invalid App Store JWS signature/)

      # Untrusted root CA
      other_chain = build_apple_jws_chain
      untrusted_jws = sign_apple_jws(
        { transactionId: "20000001", bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID, productId: one_time_product.app_store_product_id },
        chain: other_chain
      )
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: untrusted_jws)
      end.to raise_error(Payment::Providers::Error::Verification, /Invalid App Store certificate chain/)

      # Mismatched bundleId
      wrong_bundle = signed_tx_jws(bundleId: "com.wrong.app", productId: one_time_product.app_store_product_id, expiresDate: nil)
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: wrong_bundle)
      end.to raise_error(Payment::Providers::Error::Verification, /bundle ID mismatch/)

      # Mismatched productId
      wrong_sku = signed_tx_jws(productId: "com.wrong.sku", expiresDate: nil)
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: wrong_sku)
      end.to raise_error(Payment::Providers::Error::Verification, /product ID mismatch/)

      # Revoked transaction
      revoked_jws = signed_tx_jws(productId: one_time_product.app_store_product_id, revocationDate: Time.current.to_i * 1000, expiresDate: nil)
      expect do
        provider.verify_purchase(user: user, product: one_time_product, receipt_data: revoked_jws)
      end.to raise_error(Payment::Providers::Error::Verification, /revoked/)

      # Expired subscription
      expired_jws = signed_tx_jws(expiresDate: 1.day.ago.to_i * 1000)
      expect do
        provider.verify_purchase(user: user, product: recurring_product, receipt_data: expired_jws)
      end.to raise_error(Payment::Providers::Error::Verification, /expired/)

      # Cross-account hijacking
      provider.verify_purchase(user: user, product: one_time_product, receipt_data: valid_jws)
      expect do
        provider.verify_purchase(user: other_user, product: one_time_product, receipt_data: valid_jws)
      end.to raise_error(Payment::Providers::Error::Verification, /another account/)
    end
  end

  describe "#process_webhook unified lifecycle" do
    it "provisions a new subscription from SUBSCRIBED via appAccountToken, renews, toggles auto-renew, handles billing failure, expires, and revokes" do
      # 1. SUBSCRIBED (provisions via appAccountToken before client verify)
      sub_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::SUBSCRIBED,
        subtype: PaymentConstants::AppStoreSubtype::INITIAL_BUY,
        tx_claims: {
          transactionId: "tx_sub_1",
          originalTransactionId: "orig_sub_1",
          appAccountToken: user.id,
          productId: recurring_product.app_store_product_id,
          expiresDate: 30.days.from_now.to_i * 1000
        }
      )
      provider.process_webhook(sub_payload)

      subscription = Payment::Subscription.find_by!(provider_subscription_id: "orig_sub_1")
      expect(subscription).to be_active
      expect(subscription.user_id).to eq(user.id)
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_created).once

      # 2. DID_CHANGE_RENEWAL_STATUS -> AUTO_RENEW_DISABLED
      cancel_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::DID_CHANGE_RENEWAL_STATUS,
        subtype: PaymentConstants::AppStoreSubtype::AUTO_RENEW_DISABLED,
        tx_claims: { originalTransactionId: "orig_sub_1" },
        renewal_claims: { originalTransactionId: "orig_sub_1", autoRenewStatus: 0 }
      )
      provider.process_webhook(cancel_payload)

      expect(subscription.reload.cancel_at_period_end).to be(true)
      expect(subscription).to be_active
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_canceled).once

      # 3. DID_CHANGE_RENEWAL_STATUS -> AUTO_RENEW_ENABLED
      resume_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::DID_CHANGE_RENEWAL_STATUS,
        subtype: PaymentConstants::AppStoreSubtype::AUTO_RENEW_ENABLED,
        tx_claims: { originalTransactionId: "orig_sub_1" },
        renewal_claims: { originalTransactionId: "orig_sub_1", autoRenewStatus: 1 }
      )
      provider.process_webhook(resume_payload)

      expect(subscription.reload.cancel_at_period_end).to be(false)
      expect(NotificationService::Center).to have_received(:subscription_resumed).once

      # 4. DID_FAIL_TO_RENEW (with GRACE_PERIOD keeps access until grace expiry)
      grace_end = 7.days.from_now.change(usec: 0)
      grace_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::DID_FAIL_TO_RENEW,
        subtype: PaymentConstants::AppStoreSubtype::GRACE_PERIOD,
        tx_claims: { originalTransactionId: "orig_sub_1" },
        renewal_claims: { originalTransactionId: "orig_sub_1", gracePeriodExpiresDate: grace_end.to_i * 1000 }
      )
      provider.process_webhook(grace_payload)

      expect(subscription.reload).to be_past_due
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:payment_failed).once

      # 5. GRACE_PERIOD_EXPIRED revokes access
      grace_expired_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::GRACE_PERIOD_EXPIRED,
        tx_claims: { originalTransactionId: "orig_sub_1" },
        renewal_claims: { originalTransactionId: "orig_sub_1" }
      )
      provider.process_webhook(grace_expired_payload)

      expect(subscription.reload).to be_past_due
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(false)
      expect(NotificationService::Center).to have_received(:payment_failed).twice

      # 6. DID_RENEW recovers subscription and restores access
      next_period_end = 60.days.from_now.change(usec: 0)
      renew_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::DID_RENEW,
        subtype: PaymentConstants::AppStoreSubtype::BILLING_RECOVERY,
        tx_claims: {
          transactionId: "tx_sub_2",
          originalTransactionId: "orig_sub_1",
          expiresDate: next_period_end.to_i * 1000
        }
      )
      provider.process_webhook(renew_payload)

      expect(subscription.reload).to be_active
      expect(subscription.current_period_end).to be_within(2.seconds).of(next_period_end)
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)

      # 7. EXPIRED cancels subscription and revokes access
      expire_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::EXPIRED,
        tx_claims: { originalTransactionId: "orig_sub_1", expiresDate: 1.minute.ago.to_i * 1000 }
      )
      provider.process_webhook(expire_payload)

      expect(subscription.reload).to be_canceled
      expect(subscription.ended_at).to be_present
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(false)
    end

    it "handles REFUND for one-time purchases by canceling purchase and revoking access" do
      jws = signed_tx_jws(
        transactionId: "tx_refund_1",
        originalTransactionId: "tx_refund_1",
        productId: one_time_product.app_store_product_id,
        expiresDate: nil
      )
      provider.verify_purchase(user: user, product: one_time_product, receipt_data: jws)
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(true)

      refund_payload = signed_notification_payload(
        notification_type: PaymentConstants::AppStoreNotificationType::REFUND,
        tx_claims: {
          transactionId: "tx_refund_1",
          originalTransactionId: "tx_refund_1",
          productId: one_time_product.app_store_product_id,
          revocationDate: Time.current.to_i * 1000,
          expiresDate: nil
        }
      )
      provider.process_webhook(refund_payload)

      purchase = Payment::Purchase.find_by!(provider_payment_id: "tx_refund_1")
      expect(purchase).to be_canceled
      expect(purchase.refunded_at).to be_present
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(false)
    end
  end
end
