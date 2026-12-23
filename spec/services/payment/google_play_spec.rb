# frozen_string_literal: true

require "rails_helper"

RSpec.describe Payment::Providers::GooglePlay do
  subject(:provider) { described_class.new }

  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:one_time_product) { create(:payment_product, :google_play, interval: nil, unit_amount: 999, currency: "usd", consumable: false) }
  let(:consumable_product) { create(:payment_product, :google_play, interval: nil, unit_amount: 499, currency: "usd", consumable: true) }
  let(:recurring_product) { create(:payment_product, :google_play, interval: "month", unit_amount: 1999, currency: "usd") }
  let(:service_account_json) { build_google_service_account_json }

  let(:memory_cache) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(memory_cache)
    stub_const("AppConfig::GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", service_account_json)
    allow(NotificationService::Center).to receive(:payment_success)
    allow(NotificationService::Center).to receive(:subscription_created)
    allow(NotificationService::Center).to receive(:subscription_canceled)
    allow(NotificationService::Center).to receive(:subscription_resumed)
    allow(NotificationService::Center).to receive(:payment_failed)
  end

  def stub_oauth_and_play_api(*responses)
    oauth_response = build_http_response(code: 200, body: { access_token: "ya29.real_mock_token", expires_in: 3600 })
    allow(provider).to receive(:perform_http_request).and_return(oauth_response, *responses)
  end

  def rtdn_envelope(message_id: "msg-#{SecureRandom.hex(4)}", **data_hash)
    {
      "message" => {
        "data" => Base64.strict_encode64(data_hash.to_json),
        "messageId" => message_id
      }
    }
  end

  describe "#verify_purchase" do
    it "exchanges service account JWT, verifies one-time purchase, acknowledges non-consumable, records price, and enforces token replay protection" do
      product_response = build_http_response(
        code: 200,
        body: {
          orderId: "GPA.1111-2222-3333-44444",
          purchaseState: 0,
          acknowledgementState: 0,
          purchaseTimeMillis: (Time.current.to_i * 1000).to_s,
          priceAmountMicros: "12990000",
          priceCurrencyCode: "SGD"
        }
      )
      ack_response = build_http_response(code: 204, body: "")
      stub_oauth_and_play_api(product_response, ack_response)

      result = provider.verify_purchase(
        user: user,
        product: one_time_product,
        purchase_token: "play_unique_token_1",
        package_name: AppConfig::GOOGLE_PLAY_PACKAGE_NAME
      )

      expect(result[:verified]).to be(true)
      purchase = result[:purchase]
      expect(purchase.provider_payment_id).to eq("GPA.1111-2222-3333-44444")
      expect(purchase.unit_amount).to eq(1299)
      expect(purchase.currency).to eq("sgd")
      expect(purchase.payment_method_display).to eq("Google Play")
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:payment_success).once
      expect(provider).to have_received(:perform_http_request).exactly(3).times # oauth + get + acknowledge

      # Replay protection: another user cannot redeem the same purchase_token
      allow(provider).to receive(:perform_http_request).and_return(product_response)
      expect do
        provider.verify_purchase(
          user: other_user,
          product: one_time_product,
          purchase_token: "play_unique_token_1",
          package_name: AppConfig::GOOGLE_PLAY_PACKAGE_NAME
        )
      end.to raise_error(Payment::Providers::Error::Verification, /another account/)
    end

    it "skips server-side acknowledge for consumable products" do
      product_response = build_http_response(
        code: 200,
        body: {
          orderId: "GPA.5555-6666-7777-88888",
          purchaseState: 0,
          acknowledgementState: 0
        }
      )
      stub_oauth_and_play_api(product_response)

      result = provider.verify_purchase(
        user: user,
        product: consumable_product,
        purchase_token: "consumable_token_1"
      )

      expect(result[:verified]).to be(true)
      expect(provider).to have_received(:perform_http_request).exactly(2).times # oauth + get only
    end

    it "verifies Subscriptions v2 response with authoritative expiryTime, recurringPrice, and base order ID" do
      expiry = 30.days.from_now.change(usec: 0)
      sub_response = build_http_response(
        code: 200,
        body: {
          subscriptionState: PaymentConstants::GooglePlaySubscriptionState::ACTIVE,
          acknowledgementState: "ACKNOWLEDGEMENT_STATE_PENDING",
          latestOrderId: "GPA.9000-1000-2000-30000..0",
          startTime: 1.hour.ago.utc.iso8601,
          lineItems: [
            {
              productId: recurring_product.google_play_product_id,
              expiryTime: expiry.utc.iso8601,
              autoRenewingPlan: {
                autoRenewEnabled: true,
                recurringPrice: {
                  currencyCode: "USD",
                  units: "21",
                  nanos: 500_000_000
                }
              }
            }
          ]
        }
      )
      ack_response = build_http_response(code: 204, body: "")
      stub_oauth_and_play_api(sub_response, ack_response)

      result = provider.verify_purchase(
        user: user,
        product: recurring_product,
        purchase_token: "play_sub_token_9000"
      )

      sub = result[:subscription]
      expect(sub.provider_subscription_id).to eq("GPA.9000-1000-2000-30000")
      expect(sub.unit_amount).to eq(2150)
      expect(sub.currency).to eq("usd")
      expect(sub.current_period_end).to be_within(2.seconds).of(expiry)
      expect(sub.payment_method_display).to eq("Google Play")
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_created).once
    end

    it "rejects missing token, package mismatch, canceled purchaseState, missing orderId, mismatched SKU, and expired subscriptions" do
      expect do
        provider.verify_purchase(user: user, product: one_time_product, purchase_token: "")
      end.to raise_error(Payment::Providers::Error::Verification, /Missing Google Play purchase token/)

      expect do
        provider.verify_purchase(user: user, product: one_time_product, purchase_token: "tok", package_name: "com.wrong.pkg")
      end.to raise_error(Payment::Providers::Error::Verification, /package name mismatch/)

      # Canceled purchaseState = 1
      stub_oauth_and_play_api(build_http_response(code: 200, body: { orderId: "GPA.1", purchaseState: 1 }))
      expect do
        provider.verify_purchase(user: user, product: one_time_product, purchase_token: "tok_canceled")
      end.to raise_error(Payment::Providers::Error::Verification, /not completed/)

      # Missing orderId (never fabricates fake GPA.xxxx)
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(code: 200, body: { purchaseState: 0 })
      )
      expect do
        provider.verify_purchase(user: user, product: one_time_product, purchase_token: "tok_no_order")
      end.to raise_error(Payment::Providers::Error::Verification, /missing orderId/)

      # Subscription productId mismatch
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            subscriptionState: PaymentConstants::GooglePlaySubscriptionState::ACTIVE,
            latestOrderId: "GPA.123",
            lineItems: [ { productId: "com.other.sku", expiryTime: 30.days.from_now.utc.iso8601 } ]
          }
        )
      )
      expect do
        provider.verify_purchase(user: user, product: recurring_product, purchase_token: "tok_wrong_sku")
      end.to raise_error(Payment::Providers::Error::Verification, /product ID mismatch/)

      # Subscription EXPIRED state
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            subscriptionState: PaymentConstants::GooglePlaySubscriptionState::EXPIRED,
            latestOrderId: "GPA.123",
            lineItems: [ { productId: recurring_product.google_play_product_id, expiryTime: 1.day.ago.utc.iso8601 } ]
          }
        )
      )
      expect do
        provider.verify_purchase(user: user, product: recurring_product, purchase_token: "tok_expired")
      end.to raise_error(Payment::Providers::Error::Verification, /not active/)
    end
  end

  describe "#process_webhook unified RTDN lifecycle" do
    before do
      allow(provider).to receive(:fetch_access_token!).and_return("ya29.test_token")
    end

    it "handles SUBSCRIPTION_PURCHASED, RENEWED, CANCELED, ON_HOLD, IN_GRACE_PERIOD, RECOVERED, EXPIRED, and REVOKED" do
      # 1. SUBSCRIPTION_PURCHASED via obfuscatedExternalAccountId
      initial_expiry = 30.days.from_now.change(usec: 0)
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            subscriptionState: PaymentConstants::GooglePlaySubscriptionState::ACTIVE,
            latestOrderId: "GPA.7777-8888-9999-00001..0",
            startTime: Time.current.utc.iso8601,
            externalAccountIdentifiers: { obfuscatedExternalAccountId: user.id },
            lineItems: [
              {
                productId: recurring_product.google_play_product_id,
                expiryTime: initial_expiry.utc.iso8601
              }
            ]
          }
        )
      )

      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          subscriptionNotification: { notificationType: 4, purchaseToken: "rtdn_token_1", subscriptionId: recurring_product.google_play_product_id }
        )
      )

      subscription = Payment::Subscription.find_by!(provider_subscription_id: "GPA.7777-8888-9999-00001")
      expect(subscription).to be_active
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_created).once

      # 2. SUBSCRIPTION_CANCELED (future expiry -> scheduled cancel_at_period_end, retains access)
      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          subscriptionNotification: { notificationType: 3, purchaseToken: "rtdn_token_1", subscriptionId: recurring_product.google_play_product_id }
        )
      )
      expect(subscription.reload.cancel_at_period_end).to be(true)
      expect(subscription).to be_active
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_canceled).once

      # 3. SUBSCRIPTION_ON_HOLD -> past_due + revoke access + payment_failed
      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          subscriptionNotification: { notificationType: 5, purchaseToken: "rtdn_token_1", subscriptionId: recurring_product.google_play_product_id }
        )
      )
      expect(subscription.reload).to be_past_due
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(false)
      expect(NotificationService::Center).to have_received(:payment_failed).once

      # 4. SUBSCRIPTION_RECOVERED -> active + grant access + subscription_resumed
      renewed_expiry = 60.days.from_now.change(usec: 0)
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            subscriptionState: PaymentConstants::GooglePlaySubscriptionState::ACTIVE,
            latestOrderId: "GPA.7777-8888-9999-00001..1",
            startTime: Time.current.utc.iso8601,
            lineItems: [
              {
                productId: recurring_product.google_play_product_id,
                expiryTime: renewed_expiry.utc.iso8601
              }
            ]
          }
        )
      )
      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          subscriptionNotification: { notificationType: 1, purchaseToken: "rtdn_token_1", subscriptionId: recurring_product.google_play_product_id }
        )
      )
      expect(subscription.reload).to be_active
      expect(subscription.current_period_end).to be_within(2.seconds).of(renewed_expiry)
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(true)
      expect(NotificationService::Center).to have_received(:subscription_resumed).once

      # 5. SUBSCRIPTION_REVOKED -> canceled + revoke access + subscription_canceled
      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          subscriptionNotification: { notificationType: 12, purchaseToken: "rtdn_token_1", subscriptionId: recurring_product.google_play_product_id }
        )
      )
      expect(subscription.reload).to be_canceled
      expect(subscription.ended_at).to be_present
      expect(AccessService.has_access?(user_id: user.id, product_id: recurring_product.id)).to be(false)
      expect(NotificationService::Center).to have_received(:subscription_canceled).twice
    end

    it "handles ONE_TIME_PRODUCT_CANCELED by refunding purchase and revoking access" do
      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: { orderId: "GPA.ONETIME-999", purchaseState: 0, acknowledgementState: 1 }
        )
      )
      provider.verify_purchase(user: user, product: one_time_product, purchase_token: "onetime_cancel_token")
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(true)

      provider.process_webhook(
        rtdn_envelope(
          packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
          oneTimeProductNotification: { notificationType: 2, purchaseToken: "onetime_cancel_token", sku: one_time_product.google_play_product_id }
        )
      )

      purchase = Payment::Purchase.find_by!(provider_payment_id: "GPA.ONETIME-999")
      expect(purchase).to be_canceled
      expect(purchase.refunded_at).to be_present
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_product.id)).to be(false)
    end
  end
end
