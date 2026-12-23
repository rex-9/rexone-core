require "rails_helper"

RSpec.describe "V1 Payments API", type: :request do
  let(:user) { create(:user) }
  let(:token) { jwt_for(user) }
  let(:headers) { authorization_headers(token) }
  let(:product) { create(:payment_product, interval: nil) }

  before do
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    grant_permissions(user, IamConstants::Resource::PAYMENT_PAYMENTS, :create, :read)
  end

  describe "POST /v1/payment/session" do
    it "creates a checkout session successfully" do
      allow(Payment::Providers::Client).to receive(:create_checkout_session)
        .with(
          user_id: user.id,
          product_id: product.id,
          success_url: "https://example.com/success",
          cancel_url: "https://example.com/cancel",
          platform: AuthConstants::Platform::WEB
        )
        .and_return(checkout_url: "https://stripe.com/pay", session_id: "cs_test_123")

      post "/v1/payment/session",
           params: {
             product_id: product.id,
             success_url: "https://example.com/success",
             cancel_url: "https://example.com/cancel"
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        "checkout_url" => "https://stripe.com/pay",
        "session_id" => "cs_test_123"
      )
    end

    it "rejects when active subscription already exists for recurring product" do
      recurring_product = create(:payment_product, interval: "month")
      create(:payment_subscription, user: user, product: recurring_product, status: "active")

      post "/v1/payment/session",
           params: { product_id: recurring_product.id },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "grants access directly for free products without creating a Stripe checkout session" do
      free_product = create(:payment_product, unit_amount: 0, interval: nil)
      expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

      post "/v1/payment/session",
           params: { product_id: free_product.id },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        "free_access_granted" => true,
        "product_id" => free_product.id
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: free_product.id)).to be(true)
    end

    it "rejects free product checkout when active access already exists" do
      free_product = create(:payment_product, unit_amount: 0, interval: nil)
      AccessService.grant(user_id: user.id, product_id: free_product.id)

      post "/v1/payment/session",
           params: { product_id: free_product.id },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "creates a checkout session with valid coupon" do
      coupon = create(:payment_coupon, coupon_type: :percentage, amount: 20, code: "SAVE20")
      allow(Payment::Providers::Client).to receive(:create_checkout_session)
        .with(
          user_id: user.id,
          product_id: product.id,
          success_url: "https://example.com/success",
          cancel_url: "https://example.com/cancel",
          platform: AuthConstants::Platform::WEB,
          coupon: coupon
        )
        .and_return(checkout_url: "https://stripe.com/pay", session_id: "cs_test_coupon")

      post "/v1/payment/session",
           params: {
             product_id: product.id,
             success_url: "https://example.com/success",
             cancel_url: "https://example.com/cancel",
             coupon_code: "SAVE20"
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["session_id"]).to eq("cs_test_coupon")
    end

    it "grants access directly when coupon provides 100% discount" do
      free_coupon = create(:payment_coupon, coupon_type: :percentage, amount: 100, code: "FREE100")
      expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

      post "/v1/payment/session",
           params: {
             product_id: product.id,
             coupon_code: "free100"
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        "free_access_granted" => true,
        "product_id" => product.id,
        "coupon_code" => "FREE100"
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(true)
      expect(Payment::UserCoupon.where(coupon: free_coupon, user: user, product: product)).to exist
    end

    it "routes to Stripe Checkout when 100% discount coupon is applied to recurring product" do
      recurring_product = create(:payment_product, interval: :month)
      free_coupon = create(:payment_coupon, coupon_type: :percentage, amount: 100, code: "FREE100")

      allow(Payment::Providers::Client).to receive(:create_checkout_session)
        .with(
          user_id: user.id,
          product_id: recurring_product.id,
          success_url: nil,
          cancel_url: nil,
          platform: AuthConstants::Platform::WEB,
          coupon: free_coupon
        )
        .and_return(checkout_url: "https://stripe.com/pay_sub", session_id: "cs_test_sub_100")

      post "/v1/payment/session",
           params: {
             product_id: recurring_product.id,
             coupon_code: "free100"
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data["session_id"]).to eq("cs_test_sub_100")
      expect(response_data["checkout_url"]).to eq("https://stripe.com/pay_sub")
    end

    it "forwards X-Platform to Checkout creation for mobile clients" do
      allow(Payment::Providers::Client).to receive(:create_checkout_session)
        .with(
          user_id: user.id,
          product_id: product.id,
          success_url: nil,
          cancel_url: nil,
          platform: AuthConstants::Platform::IOS
        )
        .and_return(checkout_url: "https://stripe.com/pay_ios", session_id: "cs_test_ios")

      post "/v1/payment/session",
           params: { product_id: product.id },
           headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::IOS)

      expect(response).to have_http_status(:ok)
      expect(response_data["session_id"]).to eq("cs_test_ios")
    end

    it "rejects checkout when coupon code is invalid" do
      post "/v1/payment/session",
           params: {
             product_id: product.id,
             coupon_code: "NONEXISTENT"
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects Stripe checkout for IAP-only paid products where available_on_stripe is false" do
      play_only = create(:payment_product, :google_play, interval: nil, unit_amount: 1000)

      post "/v1/payment/session",
           params: { product_id: play_only.id },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to eq(MessageService::Payment.t(MessageService::Payment::STRIPE_NOT_SUPPORTED))
    end

    context "with strict OS IAP enforcement enabled" do
      before { SettingService.clear_cache! }
      after { SettingService.clear_cache! }

      it "rejects paid iOS checkout with 422 when payment.iap_ios_enabled is true" do
        create(
          :setting,
          :boolean_setting,
          :public_setting,
          key: SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED,
          category: SettingConstants::Category::PAYMENT,
          value: "true",
          default_value: "false"
        )
        expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

        post "/v1/payment/session",
             params: { product_id: product.id },
             headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::IOS)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response_status["error"]).to eq(
          MessageService::Payment.t(MessageService::Payment::IAP_REQUIRED_ON_PLATFORM)
        )
      end

      it "rejects paid Android checkout with 422 when payment.iap_android_enabled is true" do
        create(
          :setting,
          :boolean_setting,
          :public_setting,
          key: SettingConstants::Keys::PAYMENT_IAP_ANDROID_ENABLED,
          category: SettingConstants::Category::PAYMENT,
          value: "true",
          default_value: "false"
        )
        expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

        post "/v1/payment/session",
             params: { product_id: product.id },
             headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::ANDROID)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response_status["error"]).to eq(
          MessageService::Payment.t(MessageService::Payment::IAP_REQUIRED_ON_PLATFORM)
        )
      end

      it "still allows Web Stripe checkout when both mobile IAP flags are true" do
        create(
          :setting,
          :boolean_setting,
          :public_setting,
          key: SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED,
          category: SettingConstants::Category::PAYMENT,
          value: "true",
          default_value: "false"
        )
        create(
          :setting,
          :boolean_setting,
          :public_setting,
          key: SettingConstants::Keys::PAYMENT_IAP_ANDROID_ENABLED,
          category: SettingConstants::Category::PAYMENT,
          value: "true",
          default_value: "false"
        )
        allow(Payment::Providers::Client).to receive(:create_checkout_session)
          .with(
            user_id: user.id,
            product_id: product.id,
            success_url: nil,
            cancel_url: nil,
            platform: AuthConstants::Platform::WEB
          )
          .and_return(checkout_url: "https://stripe.com/pay_web", session_id: "cs_test_web")

        post "/v1/payment/session",
             params: { product_id: product.id },
             headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::WEB)

        expect(response).to have_http_status(:ok)
        expect(response_data["session_id"]).to eq("cs_test_web")
      end

      it "still grants free product access on iOS and Android even when OS IAP flags are true" do
        create(
          :setting,
          :boolean_setting,
          :public_setting,
          key: SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED,
          category: SettingConstants::Category::PAYMENT,
          value: "true",
          default_value: "false"
        )
        free_product = create(:payment_product, :free)

        post "/v1/payment/session",
             params: { product_id: free_product.id },
             headers: headers.merge(AuthConstants::Headers::PLATFORM => AuthConstants::Platform::IOS)

        expect(response).to have_http_status(:ok)
        expect(response_data["free_access_granted"]).to be(true)
        expect(AccessService.has_access?(user_id: user.id, product_id: free_product.id)).to be(true)
      end
    end

    context "with cross-provider active subscription protection" do
      it "blocks subscribing to recurring Product B when user already has an active Web Stripe subscription on Product A" do
        product_a = create(:payment_product, interval: "month", name: "Web Monthly")
        product_b = create(:payment_product, interval: "year", name: "Web Yearly")
        create(:payment_subscription, user: user, product: product_a, provider: PaymentConstants::Provider::STRIPE, status: "active")
        expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

        post "/v1/payment/session",
             params: { product_id: product_b.id },
             headers: headers

        expect(response).to have_http_status(:unprocessable_content)
        expect(response_status["message"]).to eq(MessageService::Payment.t(MessageService::Payment::ALREADY_SUBSCRIBED))
        expect(response_status["error"]).to eq(MessageService::Payment.t(MessageService::Payment::ACTIVE_SUBSCRIPTION_EXISTS))
      end

      it "blocks subscribing to recurring Product B when user already has an active Apple App Store subscription on Product A" do
        product_a = create(:payment_product, :app_store, interval: "month", name: "iOS Monthly")
        product_b = create(:payment_product, interval: "year", name: "Web Yearly")
        create(
          :payment_subscription,
          user: user,
          product: product_a,
          provider: PaymentConstants::Provider::APP_STORE,
          provider_subscription_item_id: nil,
          provider_price_id: nil,
          status: "active"
        )
        expect(Payment::Providers::Client).not_to receive(:create_checkout_session)

        post "/v1/payment/session",
             params: { product_id: product_b.id },
             headers: headers

        expect(response).to have_http_status(:unprocessable_content)
        expect(response_status["error"]).to eq(MessageService::Payment.t(MessageService::Payment::ACTIVE_SUBSCRIPTION_EXISTS))
      end

      it "still allows purchasing a one-time product while user holds an active recurring subscription" do
        recurring_product = create(:payment_product, interval: "month")
        create(:payment_subscription, user: user, product: recurring_product, provider: PaymentConstants::Provider::STRIPE, status: "active")
        allow(Payment::Providers::Client).to receive(:create_checkout_session)
          .and_return(checkout_url: "https://stripe.com/pay_addon", session_id: "cs_addon_1")

        post "/v1/payment/session",
             params: { product_id: product.id },
             headers: headers

        expect(response).to have_http_status(:ok)
        expect(response_data["session_id"]).to eq("cs_addon_1")
      end
    end
  end

  describe "GET /v1/payment/session/:session_id" do
    it "returns session status from payment client" do
      allow(Payment::Providers::Client).to receive(:get_session)
        .with("cs_test_123", user_id: user.id)
        .and_return(status: "complete", payment_status: "paid")

      get "/v1/payment/session/cs_test_123", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include("status" => "complete", "payment_status" => "paid")
    end

    it "returns 404 when session is not found" do
      allow(Payment::Providers::Client).to receive(:get_session)
        .with("cs_unknown", user_id: user.id)
        .and_return(error: "Session not found")

      get "/v1/payment/session/cs_unknown", headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /v1/payment/verify" do
    let(:play_product) { create(:payment_product, :google_play, interval: nil, unit_amount: 999) }
    let(:store_product) { create(:payment_product, :app_store, interval: "month", unit_amount: 1999) }
    let(:apple_chain) { build_apple_jws_chain }
    let(:google_provider) { Payment::Providers::Client.for_provider(PaymentConstants::Provider::GOOGLE_PLAY) }
    let(:app_store_provider) { Payment::Providers::Client.for_provider(PaymentConstants::Provider::APP_STORE) }

    before do
      Payment::Providers::Client.reset_providers!
      allow(app_store_provider).to receive(:trusted_root_certificates).and_return([ apple_chain[:root_cert] ])
      allow(google_provider).to receive(:fetch_access_token!).and_return("ya29.test_access_token")
    end

    after do
      Payment::Providers::Client.reset_providers!
    end

    it "verifies and provisions Google Play one-time purchase via Play Developer API" do
      allow(google_provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            "orderId" => "GPA.3344-5566-7788-99001",
            "purchaseState" => 0,
            "acknowledgementState" => 1,
            "purchaseTimeMillis" => (Time.current.to_i * 1000).to_s,
            "priceAmountMicros" => "10990000",
            "priceCurrencyCode" => "USD"
          }
        )
      )

      post "/v1/payment/verify",
           params: {
             product_id: play_product.id,
             provider: PaymentConstants::Provider::GOOGLE_PLAY,
             purchase_token: "token_play_123",
             package_name: AppConfig::GOOGLE_PLAY_PACKAGE_NAME
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_status["message"]).to eq(MessageService::Payment.t(MessageService::Payment::VERIFIED_AND_GRANTED))
      expect(response_data).to include(
        "verified" => true,
        "product_id" => play_product.id,
        "provider" => PaymentConstants::Provider::GOOGLE_PLAY
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: play_product.id)).to be(true)
      purchase = Payment::Purchase.find_by(provider: PaymentConstants::Provider::GOOGLE_PLAY, user: user)
      expect(purchase).to be_present
      expect(purchase.provider_payment_id).to eq("GPA.3344-5566-7788-99001")
      expect(purchase.unit_amount).to eq(1099)
      expect(purchase.succeeded?).to be(true)
    end

    it "verifies and provisions App Store subscription via signed x5c ES256 JWS" do
      expires_ms = (30.days.from_now.to_i * 1000)
      signed_jws = sign_apple_jws(
        {
          transactionId: "2000000123456789",
          originalTransactionId: "2000000123400000",
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          productId: store_product.app_store_product_id,
          purchaseDate: Time.current.to_i * 1000,
          expiresDate: expires_ms,
          price: 19990,
          currency: "USD"
        },
        chain: apple_chain
      )

      post "/v1/payment/verify",
           params: {
             product_id: store_product.id,
             provider: PaymentConstants::Provider::APP_STORE,
             transaction_id: "2000000123456789",
             receipt_data: signed_jws
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        "verified" => true,
        "product_id" => store_product.id,
        "provider" => PaymentConstants::Provider::APP_STORE
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: store_product.id)).to be(true)
      subscription = Payment::Subscription.find_by(provider: PaymentConstants::Provider::APP_STORE, user: user)
      expect(subscription).to be_present
      expect(subscription.provider_subscription_id).to eq("2000000123400000")
      expect(subscription.unit_amount).to eq(1999)
      expect(subscription.active?).to be(true)
    end

    it "resolves products via store_product_id for Restore Purchases without product_id" do
      signed_jws = sign_apple_jws(
        {
          transactionId: "2000000999888777",
          originalTransactionId: "2000000999888000",
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          productId: store_product.app_store_product_id,
          purchaseDate: Time.current.to_i * 1000,
          expiresDate: 30.days.from_now.to_i * 1000
        },
        chain: apple_chain
      )

      post "/v1/payment/verify",
           params: {
             store_product_id: store_product.app_store_product_id,
             provider: PaymentConstants::Provider::APP_STORE,
             receipt_data: signed_jws
           },
           headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        "verified" => true,
        "product_id" => store_product.id,
        "provider" => PaymentConstants::Provider::APP_STORE
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: store_product.id)).to be(true)
    end

    it "rejects stripe as a provider on /v1/payment/verify" do
      post "/v1/payment/verify",
           params: {
             product_id: product.id,
             provider: PaymentConstants::Provider::STRIPE,
             transaction_id: "cs_test_123"
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to eq(
        MessageService::Payment.t(MessageService::Payment::UNSUPPORTED_PROVIDER, provider: PaymentConstants::Provider::STRIPE)
      )
    end

    it "rejects custom Stripe coupon codes on IAP verification" do
      post "/v1/payment/verify",
           params: {
             product_id: play_product.id,
             provider: PaymentConstants::Provider::GOOGLE_PLAY,
             purchase_token: "play_token_with_coupon",
             coupon_code: "PLAY25"
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to eq(MessageService::Payment.t(MessageService::Payment::IAP_COUPONS_NOT_SUPPORTED))
      expect(AccessService.has_access?(user_id: user.id, product_id: play_product.id)).to be(false)
    end

    it "rejects forged App Store JWS receipts with 422" do
      post "/v1/payment/verify",
           params: {
             product_id: store_product.id,
             provider: PaymentConstants::Provider::APP_STORE,
             receipt_data: "not-a-valid-jws"
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(AccessService.has_access?(user_id: user.id, product_id: store_product.id)).to be(false)
    end

    it "rejects when neither product_id nor store_product_id is supplied" do
      post "/v1/payment/verify",
           params: {
             provider: PaymentConstants::Provider::GOOGLE_PLAY,
             purchase_token: "token_without_product"
           },
           headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to eq(MessageService::Payment.t(MessageService::Payment::PRODUCT_IDENTIFIER_REQUIRED))
    end
  end
end
