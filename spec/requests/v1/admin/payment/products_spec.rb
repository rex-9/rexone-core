# frozen_string_literal: true

require "rails_helper"

RSpec.describe "V1 Admin Payment Products API", type: :request do
  let(:admin_user) { create(:user, :admin) }
  let(:token) { jwt_for(admin_user) }
  let(:headers) { authorization_headers(token) }

  before do
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    grant_admin_permissions(admin_user, "payment_products", :read, :create, :update, :delete)
  end

  describe "GET /v1/admin/payment/products" do
    it "lists active products with pagination" do
      create_list(:payment_product, 3)

      get "/v1/admin/payment/products", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(3)
      expect(response_meta["config"]).to include(
        "currencies" => PaymentConstants::Currency::ALL,
        "intervals" => PaymentConstants::BillingInterval::ALL,
        "providers" => PaymentConstants::Provider::ALL,
        "stripe_minimum_amounts" => MoneyService.stripe_minimum_limits,
        "stripe_default_minimum_amount" => MoneyService.stripe_default_minimum
      )
    end

    it "filters admin products by provider" do
      stripe_product = create(:payment_product)
      play_product = create(:payment_product, :google_play)
      apple_product = create(:payment_product, :app_store)

      get "/v1/admin/payment/products", params: { provider: "google_play,app_store" }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.map { |item| item["id"] }).to contain_exactly(play_product.id, apple_product.id)
      expect(response_data.map { |item| item["id"] }).not_to include(stripe_product.id)
    end

    it "lists discarded products when discarded=true" do
      product = create(:payment_product)
      product.discard!

      get "/v1/admin/payment/products?discarded=true", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(1)
      expect(response_data.first["id"]).to eq(product.id)
    end
  end

  describe "GET /v1/admin/payment/products/:id" do
    it "shows an active product" do
      product = create(:payment_product)

      get "/v1/admin/payment/products/#{product.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["id"]).to eq(product.id)
      expect(response_data["attributes"]["discarded_at"]).to be_nil
      expect(response_meta["config"]).to include(
        "stripe_minimum_amounts" => MoneyService.stripe_minimum_limits,
        "stripe_default_minimum_amount" => MoneyService.stripe_default_minimum
      )
    end

    it "shows a discarded product for inspection and restore" do
      product = create(:payment_product)
      product.discard!

      get "/v1/admin/payment/products/#{product.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["id"]).to eq(product.id)
      expect(response_data["attributes"]["discarded_at"]).to be_present
    end

    it "returns 404 for a non-existent product" do
      get "/v1/admin/payment/products/00000000-0000-0000-0000-000000000000", headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /v1/admin/payment/products" do
    it "creates a free product with nil provider and zero unit amount" do
      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "Free Community Starter",
               description: "Always free plan",
               unit_amount: 0,
               currency: "usd",
               active: true
             }
           },
           headers: headers

      expect(response).to have_http_status(:created)
      expect(response_data["attributes"]).to include(
        "name" => "Free Community Starter",
        "free" => true,
        "stripe_product_id" => nil,
        "stripe_price_id" => nil,
        "google_play_product_id" => nil,
        "app_store_product_id" => nil
      )
      product = Payment::Product.find(response_data["id"])
      expect(product).to be_free
      expect(product.stripe_price_id).to be_nil
    end

    it "creates a Google Play in-app purchase product" do
      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "Play Premium Tier",
               description: "Android exclusive in-app item",
               unit_amount: 1999,
               currency: "usd",
               enable_stripe: false,
               google_play_product_id: "com.rexone.sub.monthly",
               interval: "month",
               active: true
             }
           },
           headers: headers

      expect(response).to have_http_status(:created)
      expect(response_data["attributes"]).to include(
        "name" => "Play Premium Tier",
        "stripe_price_id" => nil,
        "consumable" => false,
        "google_play_product_id" => "com.rexone.sub.monthly",
        "supported_providers" => [ "google_play" ]
      )
      product = Payment::Product.find(response_data["id"])
      expect(product.available_on_stripe?).to be(false)
      expect(product.available_on_google_play?).to be(true)
      expect(product.in_app?).to be(true)
    end

    it "creates an App Store in-app purchase product with consumable flag and skips Stripe minimum" do
      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "iOS VIP Pass",
               description: "Apple exclusive in-app consumable",
               unit_amount: 25,
               currency: "usd",
               enable_stripe: false,
               consumable: true,
               app_store_product_id: "com.rexone.vip.onetime",
               active: true
             }
           },
           headers: headers

      expect(response).to have_http_status(:created)
      expect(response_data["attributes"]).to include(
        "name" => "iOS VIP Pass",
        "stripe_price_id" => nil,
        "consumable" => true,
        "app_store_product_id" => "com.rexone.vip.onetime",
        "supported_providers" => [ "app_store" ]
      )
      product = Payment::Product.find(response_data["id"])
      expect(product.available_on_app_store?).to be(true)
      expect(product.consumable?).to be(true)
      expect(product.in_app?).to be(true)
    end

    it "creates an IAP-only product with both Google Play and App Store SKUs" do
      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "Mobile Dual Store Pro",
               description: "Cross-platform mobile subscription",
               unit_amount: 999,
               currency: "usd",
               interval: "month",
               enable_stripe: false,
               google_play_product_id: "com.rexone.pro.play",
               app_store_product_id: "com.rexone.pro.store",
               active: true
             }
           },
           headers: headers

      expect(response).to have_http_status(:created)
      expect(response_data["attributes"]).to include(
        "name" => "Mobile Dual Store Pro",
        "stripe_price_id" => nil,
        "google_play_product_id" => "com.rexone.pro.play",
        "app_store_product_id" => "com.rexone.pro.store"
      )
      product = Payment::Product.find(response_data["id"])
      expect(product.available_on_google_play?).to be(true)
      expect(product.available_on_app_store?).to be(true)
      expect(product.supported_providers).to contain_exactly("google_play", "app_store")
    end

    it "creates a Hybrid product on Stripe AND both mobile stores when enable_stripe is true" do
      stripe_product = instance_double("Stripe::Product", id: "prod_hybrid")
      stripe_price = instance_double("Stripe::Price", id: "price_hybrid")
      allow(Stripe::Product).to receive(:create).and_return(stripe_product)
      allow(Stripe::Product).to receive(:update)
      allow(Stripe::Price).to receive(:create).and_return(stripe_price)

      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "Omnichannel Hybrid Pro",
               description: "Available everywhere",
               unit_amount: 1299,
               currency: "usd",
               interval: "month",
               enable_stripe: true,
               google_play_product_id: "com.rexone.hybrid.play",
               app_store_product_id: "com.rexone.hybrid.store",
               active: true
             }
           },
           headers: headers

      expect(response).to have_http_status(:created)
      expect(response_data["attributes"]).to include(
        "name" => "Omnichannel Hybrid Pro",
        "stripe_product_id" => "prod_hybrid",
        "stripe_price_id" => "price_hybrid",
        "google_play_product_id" => "com.rexone.hybrid.play",
        "app_store_product_id" => "com.rexone.hybrid.store"
      )
      expect(response_data["attributes"]["supported_providers"]).to contain_exactly("stripe", "google_play", "app_store")
    end

    it "normalizes blank SKU strings to nil across multiple Stripe-only products" do
      allow(Stripe::Product).to receive(:create).and_return(
        instance_double("Stripe::Product", id: "prod_blank_1"),
        instance_double("Stripe::Product", id: "prod_blank_2")
      )
      allow(Stripe::Product).to receive(:update)
      allow(Stripe::Price).to receive(:create).and_return(
        instance_double("Stripe::Price", id: "price_blank_1"),
        instance_double("Stripe::Price", id: "price_blank_2")
      )

      2.times do |idx|
        post "/v1/admin/payment/products",
             params: {
               product: {
                 name: "Stripe Only #{idx}",
                 unit_amount: 999,
                 currency: "usd",
                 enable_stripe: true,
                 google_play_product_id: "",
                 app_store_product_id: "   "
               }
             },
             headers: headers
        expect(response).to have_http_status(:created)
        expect(response_data["attributes"]["google_play_product_id"]).to be_nil
        expect(response_data["attributes"]["app_store_product_id"]).to be_nil
      end
    end

    it "rejects creating a paid product with zero channels enabled" do
      post "/v1/admin/payment/products",
           params: {
             product: {
               name: "Orphan Paid Plan",
               unit_amount: 999,
               currency: "usd",
               enable_stripe: false,
               google_play_product_id: "",
               app_store_product_id: ""
             }
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to include("at least one payment channel")
    end
  end

  describe "PUT /v1/admin/payment/products/:id" do
    let(:free_product) { create(:payment_product, :free) }
    let(:play_product) { create(:payment_product, :google_play) }

    it "updates free product details without converting to premium" do
      put "/v1/admin/payment/products/#{free_product.id}",
          params: {
            product: {
              name: "Updated Free Name",
              description: "Updated description"
            }
          },
          headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["attributes"]["name"]).to eq("Updated Free Name")
    end

    it "rejects converting a free product to premium" do
      put "/v1/admin/payment/products/#{free_product.id}",
          params: {
            product: {
              unit_amount: 1500
            }
          },
          headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "updates an in-app product metadata directly" do
      put "/v1/admin/payment/products/#{play_product.id}",
          params: {
            product: {
              name: "Updated Play SKU",
              consumable: true,
              google_play_product_id: "com.rexone.play.v2"
            }
          },
          headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["attributes"]["google_play_product_id"]).to eq("com.rexone.play.v2")
      expect(response_data["attributes"]["consumable"]).to be(true)
    end

    it "attaches Stripe when enabling enable_stripe on an existing Play-only product" do
      stripe_product = instance_double("Stripe::Product", id: "prod_attached")
      stripe_price = instance_double("Stripe::Price", id: "price_attached")
      allow(Stripe::Product).to receive(:create).and_return(stripe_product)
      allow(Stripe::Product).to receive(:update)
      allow(Stripe::Price).to receive(:create).and_return(stripe_price)

      put "/v1/admin/payment/products/#{play_product.id}",
          params: {
            product: {
              enable_stripe: true
            }
          },
          headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["attributes"]).to include(
        "stripe_product_id" => "prod_attached",
        "stripe_price_id" => "price_attached"
      )
    end

    it "deactivates Stripe records and clears Stripe IDs when disabling enable_stripe on a Hybrid product" do
      hybrid = create(:payment_product, :omnichannel)
      old_stripe_product_id = hybrid.stripe_product_id
      old_stripe_price_id = hybrid.stripe_price_id
      allow(Stripe::Product).to receive(:update)
      allow(Stripe::Price).to receive(:update)

      put "/v1/admin/payment/products/#{hybrid.id}",
          params: {
            product: {
              enable_stripe: false
            }
          },
          headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["attributes"]).not_to have_key("available_on_stripe")
      expect(response_data["attributes"]["stripe_product_id"]).to be_nil
      expect(response_data["attributes"]["stripe_price_id"]).to be_nil
      expect(response_data["attributes"]["supported_providers"]).to contain_exactly("google_play", "app_store")
      expect(Stripe::Product).to have_received(:update).with(old_stripe_product_id, active: false)
      expect(Stripe::Price).to have_received(:update).with(old_stripe_price_id, active: false)
    end
  end

  describe "POST /v1/admin/payment/products/:id/discard and undiscard" do
    let(:free_product) { create(:payment_product, :free) }

    it "discards and restores a non-stripe product cleanly" do
      post "/v1/admin/payment/products/#{free_product.id}/discard", headers: headers
      expect(response).to have_http_status(:ok)
      expect(free_product.reload).to be_discarded

      post "/v1/admin/payment/products/#{free_product.id}/undiscard", headers: headers
      expect(response).to have_http_status(:ok)
      expect(free_product.reload).not_to be_discarded
    end
  end
end
