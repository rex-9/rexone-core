require "rails_helper"

RSpec.describe "V1 Payment Subscriptions API", type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:token) { jwt_for(user) }
  let(:headers) { authorization_headers(token) }
  let(:product) { create(:payment_product, name: "VIP Sub") }

  before do
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    allow(NotificationService::Center).to receive(:subscription_canceled)
    allow(NotificationService::Center).to receive(:subscription_resumed)
    grant_permissions(user, IamConstants::Resource::PAYMENT_SUBSCRIPTIONS, :read, :create, :delete)
  end

  describe "GET /v1/payment/subscriptions" do
    it "returns paginated subscriptions of the current user" do
      create_list(:payment_subscription, 3, user: user, product: product)
      create(:payment_subscription, user: other_user, product: product)

      get "/v1/payment/subscriptions", params: { limit: 2 }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(2)
      expect(response_meta.dig("pagination", "limit")).to eq(2)
      expect(response_meta.dig("pagination", "total_count")).to eq(3)
    end

    it "returns active subscriptions across all providers including Stripe-only plans when requested from mobile" do
      stripe_only_product = create(
        :payment_product,
        name: "Web Pro Annual",
        google_play_product_id: nil,
        app_store_product_id: nil,
        unit_amount: 9_900,
        currency: "usd",
        interval: "year"
      )
      mmk_apple_product = create(
        :payment_product,
        :app_store,
        name: "iOS Monthly MMK",
        unit_amount: 10_000,
        currency: "mmk",
        interval: "month"
      )
      play_product = create(:payment_product, :google_play, name: "Play Monthly", unit_amount: 1_299, currency: "usd", interval: "month")

      stripe_sub = create(
        :payment_subscription,
        user: user,
        product: stripe_only_product,
        provider: PaymentConstants::Provider::STRIPE,
        unit_amount: 9_900,
        currency: "usd",
        status: "active"
      )
      apple_sub = create(
        :payment_subscription,
        user: user,
        product: mmk_apple_product,
        provider: PaymentConstants::Provider::APP_STORE,
        provider_subscription_item_id: nil,
        provider_price_id: nil,
        unit_amount: 10_000,
        currency: "mmk",
        status: "active"
      )
      play_sub = create(
        :payment_subscription,
        user: user,
        product: play_product,
        provider: PaymentConstants::Provider::GOOGLE_PLAY,
        provider_subscription_item_id: nil,
        provider_price_id: nil,
        unit_amount: 1_299,
        currency: "usd",
        status: "active"
      )

      get "/v1/payment/subscriptions",
          headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::IOS)

      expect(response).to have_http_status(:ok)
      by_id = response_data.index_by { |item| item["id"] }
      expect(by_id.keys).to contain_exactly(stripe_sub.id, apple_sub.id, play_sub.id)

      expect(by_id[stripe_sub.id]["attributes"]).to include(
        "provider" => PaymentConstants::Provider::STRIPE,
        "provider_label" => "Stripe",
        "cancelable" => true,
        "price" => "USD 99.00",
        "product_id" => stripe_only_product.id,
        "product_name" => "Web Pro Annual",
        "product_code" => stripe_only_product.code,
        "period_label" => "yearly"
      )
      expect(by_id[stripe_sub.id]["attributes"]["current_period_end"]).to be_present

      expect(by_id[apple_sub.id]["attributes"]).to include(
        "provider" => PaymentConstants::Provider::APP_STORE,
        "cancelable" => false,
        "price" => "MMK 10,000",
        "product_name" => "iOS Monthly MMK"
      )

      expect(by_id[play_sub.id]["attributes"]).to include(
        "provider" => PaymentConstants::Provider::GOOGLE_PLAY,
        "cancelable" => false,
        "price" => "USD 12.99",
        "product_name" => "Play Monthly"
      )
    end
  end

  describe "GET /v1/payment/subscriptions/:id" do
    let(:subscription) { create(:payment_subscription, user: user, product: product) }

    it "returns subscription details" do
      get "/v1/payment/subscriptions/#{subscription.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include("id" => subscription.id)
      expect(response_data.dig("attributes", "provider_label")).to eq(PaymentConstants::Provider.label(subscription.provider))
    end
  end

  describe "POST /v1/payment/subscriptions/:id/cancel" do
    let(:subscription) do
      create(
        :payment_subscription,
        user: user,
        product: product,
        status: "active",
        cancel_at_period_end: false
      )
    end

    it "schedules cancellation and notifies" do
      allow(Payment::Providers::Client).to receive(:cancel_subscription)
        .with(subscription.provider_subscription_id)
        .and_return(
          status: "active",
          cancel_at_period_end: true,
          cancel_at: 30.days.from_now,
          canceled_at: Time.current,
          ended_at: nil
        )

      post "/v1/payment/subscriptions/#{subscription.id}/cancel", headers: headers

      expect(response).to have_http_status(:ok)
      expect(subscription.reload.cancel_at_period_end).to be true
      expect(NotificationService::Center).to have_received(:subscription_canceled)
    end

    it "rejects when already scheduled for cancellation" do
      subscription.update!(cancel_at_period_end: true)

      post "/v1/payment/subscriptions/#{subscription.id}/cancel", headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects canceling store-managed App Store and Google Play subscriptions" do
      expect(Payment::Providers::Client).not_to receive(:cancel_subscription)

      [ PaymentConstants::Provider::APP_STORE, PaymentConstants::Provider::GOOGLE_PLAY ].each do |provider|
        iap_sub = create(
          :payment_subscription,
          user: user,
          product: product,
          provider: provider,
          provider_subscription_item_id: nil,
          provider_price_id: nil,
          status: "active"
        )

        post "/v1/payment/subscriptions/#{iap_sub.id}/cancel", headers: headers

        expect(response).to have_http_status(:unprocessable_content)
        expect(response_status["error"]).to eq(
          MessageService::Payment.t(
            MessageService::Payment::STORE_MANAGED_SUBSCRIPTION,
            provider: PaymentConstants::Provider.label(provider)
          )
        )
      end
    end
  end

  describe "POST /v1/payment/subscriptions/:id/resume" do
    let(:subscription) do
      create(
        :payment_subscription,
        user: user,
        product: product,
        status: "active",
        cancel_at_period_end: true,
        cancel_at: 30.days.from_now
      )
    end

    it "resumes cancellation and notifies" do
      allow(Payment::Providers::Client).to receive(:resume_subscription)
        .with(subscription.provider_subscription_id)
        .and_return(
          status: "active",
          cancel_at_period_end: false,
          cancel_at: nil,
          canceled_at: nil,
          ended_at: nil
        )

      post "/v1/payment/subscriptions/#{subscription.id}/resume", headers: headers

      expect(response).to have_http_status(:ok)
      expect(subscription.reload.cancel_at_period_end).to be false
      expect(NotificationService::Center).to have_received(:subscription_resumed)
    end

    it "rejects when not scheduled for cancellation" do
      subscription.update!(cancel_at_period_end: false)

      post "/v1/payment/subscriptions/#{subscription.id}/resume", headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects resuming store-managed IAP subscriptions" do
      expect(Payment::Providers::Client).not_to receive(:resume_subscription)
      iap_sub = create(
        :payment_subscription,
        user: user,
        product: product,
        provider: PaymentConstants::Provider::APP_STORE,
        provider_subscription_item_id: nil,
        provider_price_id: nil,
        status: "active",
        cancel_at_period_end: true
      )

      post "/v1/payment/subscriptions/#{iap_sub.id}/resume", headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to eq(
        MessageService::Payment.t(
          MessageService::Payment::STORE_MANAGED_SUBSCRIPTION,
          provider: PaymentConstants::Provider.label(PaymentConstants::Provider::APP_STORE)
        )
      )
    end
  end

  describe "DELETE /v1/payment/subscriptions/:id" do
    it "discards an ended subscription" do
      subscription = create(
        :payment_subscription,
        user: user,
        product: product,
        status: "canceled",
        ended_at: 1.day.ago
      )

      delete "/v1/payment/subscriptions/#{subscription.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(subscription.reload.discarded_at).to be_present
    end

    it "rejects deleting an active subscription" do
      subscription = create(
        :payment_subscription,
        user: user,
        product: product,
        status: "active",
        ended_at: nil
      )

      delete "/v1/payment/subscriptions/#{subscription.id}", headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "subscriptions belonging to a discarded product" do
    let!(:discarded_product) do
      create(:payment_product, name: "Legacy Pro Plan").tap(&:discard!)
    end
    let!(:subscription) do
      create(
        :payment_subscription,
        user: user,
        product: discarded_product,
        status: "active",
        cancel_at_period_end: false
      )
    end

    it "lists, cancels, and resumes without NoMethodError while preserving the product name" do
      get "/v1/payment/subscriptions", headers: headers
      expect(response).to have_http_status(:ok)
      item = response_data.find { |entry| entry["id"] == subscription.id }
      expect(item.dig("attributes", "product_name")).to eq("Legacy Pro Plan")

      allow(NotificationService::Center).to receive(:subscription_canceled).and_call_original
      allow(NotificationService::Center).to receive(:subscription_resumed).and_call_original
      allow(NotificationService::Center).to receive(:notify).and_return(true)

      allow(Payment::Providers::Client).to receive(:cancel_subscription)
        .with(subscription.provider_subscription_id)
        .and_return(
          status: "active",
          cancel_at_period_end: true,
          cancel_at: 30.days.from_now,
          canceled_at: Time.current,
          ended_at: nil
        )

      post "/v1/payment/subscriptions/#{subscription.id}/cancel", headers: headers
      expect(response).to have_http_status(:ok)
      expect(subscription.reload.cancel_at_period_end).to be true
      expect(response_data.dig("attributes", "product_name")).to eq("Legacy Pro Plan")
      expect(response_status["message"]).to include("Legacy Pro Plan")
      expect(NotificationService::Center).to have_received(:notify).with(hash_including(data: hash_including(product_name: "Legacy Pro Plan"))).once

      allow(Payment::Providers::Client).to receive(:resume_subscription)
        .with(subscription.provider_subscription_id)
        .and_return(
          status: "active",
          cancel_at_period_end: false,
          cancel_at: nil,
          canceled_at: nil,
          ended_at: nil
        )

      post "/v1/payment/subscriptions/#{subscription.id}/resume", headers: headers
      expect(response).to have_http_status(:ok)
      expect(subscription.reload.cancel_at_period_end).to be false
      expect(response_data.dig("attributes", "product_name")).to eq("Legacy Pro Plan")
      expect(response_status["message"]).to include("Legacy Pro Plan")
    end
  end
end
