# frozen_string_literal: true

require "rails_helper"

RSpec.describe Payment::IapService, type: :service do
  let(:user) { create(:user) }
  let(:apple_chain) { build_apple_jws_chain }
  let(:app_store_provider) { Payment::Providers::Client.for_provider(PaymentConstants::Provider::APP_STORE) }

  before do
    Payment::Providers::Client.reset_providers!
    allow(app_store_provider).to receive(:trusted_root_certificates).and_return([ apple_chain[:root_cert] ])
    allow(NotificationService::Center).to receive(:payment_success)
    allow(NotificationService::Center).to receive(:subscription_created)
  end

  after do
    Payment::Providers::Client.reset_providers!
  end

  describe ".verify_and_provision cross-provider Web Stripe protection" do
    it "never overwrites or corrupts an existing Web Stripe subscription during IAP verify/restore and remains idempotent" do
      stripe_product = create(:payment_product, name: "Web Annual", interval: "year", unit_amount: 9_900)
      stripe_period_end = 180.days.from_now.change(usec: 0)
      stripe_sub = create(
        :payment_subscription,
        user: user,
        product: stripe_product,
        provider: PaymentConstants::Provider::STRIPE,
        provider_subscription_id: "sub_web_keep_intact",
        unit_amount: 9_900,
        currency: "usd",
        status: "active",
        current_period_end: stripe_period_end
      )
      AccessService.grant(user_id: user.id, product_id: stripe_product.id, expires_at: stripe_period_end)

      ios_product = create(:payment_product, :app_store, name: "iOS Monthly", interval: "month", unit_amount: 1_999)
      signed_jws = sign_apple_jws(
        {
          transactionId: "2000000555999001",
          originalTransactionId: "2000000555999000",
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          productId: ios_product.app_store_product_id,
          purchaseDate: Time.current.to_i * 1000,
          expiresDate: 30.days.from_now.to_i * 1000,
          price: 19_990,
          currency: "USD"
        },
        chain: apple_chain
      )

      first_result = described_class.verify_and_provision(
        user: user,
        provider: PaymentConstants::Provider::APP_STORE,
        store_product_id: ios_product.app_store_product_id,
        receipt_data: signed_jws
      )

      expect(first_result[:verified]).to be(true)

      # Re-verifying the same receipt must remain idempotent
      expect do
        second_result = described_class.verify_and_provision(
          user: user,
          provider: PaymentConstants::Provider::APP_STORE,
          store_product_id: ios_product.app_store_product_id,
          receipt_data: signed_jws
        )
        expect(second_result[:verified]).to be(true)
        expect(second_result[:subscription].id).to eq(first_result[:subscription].id)
      end.not_to change(Payment::Subscription, :count)

      stripe_sub.reload
      expect(stripe_sub.provider).to eq(PaymentConstants::Provider::STRIPE)
      expect(stripe_sub.provider_subscription_id).to eq("sub_web_keep_intact")
      expect(stripe_sub.status).to eq(PaymentConstants::SubscriptionStatus::ACTIVE)
      expect(stripe_sub.current_period_end).to be_within(1.second).of(stripe_period_end)
      expect(AccessService.has_access?(user_id: user.id, product_id: stripe_product.id)).to be(true)
    end

    it "preserves a longer active Web Stripe entitlement expiry when restoring an IAP receipt on the same omnichannel product" do
      omnichannel = create(:payment_product, :omnichannel, interval: "month", unit_amount: 1_999)
      stripe_period_end = 90.days.from_now.change(usec: 0)
      iap_period_end = 15.days.from_now.change(usec: 0)

      stripe_sub = create(
        :payment_subscription,
        user: user,
        product: omnichannel,
        provider: PaymentConstants::Provider::STRIPE,
        provider_subscription_id: "sub_omni_web_1",
        status: "active",
        current_period_end: stripe_period_end
      )
      AccessService.grant(user_id: user.id, product_id: omnichannel.id, expires_at: stripe_period_end)

      signed_jws = sign_apple_jws(
        {
          transactionId: "2000000888777001",
          originalTransactionId: "2000000888777000",
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          productId: omnichannel.app_store_product_id,
          purchaseDate: Time.current.to_i * 1000,
          expiresDate: iap_period_end.to_i * 1000,
          price: 19_990,
          currency: "USD"
        },
        chain: apple_chain
      )

      result = described_class.verify_and_provision(
        user: user,
        provider: PaymentConstants::Provider::APP_STORE,
        product_id: omnichannel.id,
        receipt_data: signed_jws
      )

      expect(result[:verified]).to be(true)
      expect(stripe_sub.reload).to be_active
      expect(result[:access].reload.expires_at).to be_within(1.second).of(stripe_period_end)
    end
  end
end
