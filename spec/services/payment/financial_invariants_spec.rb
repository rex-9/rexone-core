# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Financial invariants and payment hardening", type: :request do
  describe MoneyService do
    describe ".to_decimal" do
      it "parses finite numbers and numeric strings while returning zero for unsafe inputs" do
        expect(described_class.to_decimal(19.99)).to eq(BigDecimal("19.99"))
        expect(described_class.to_decimal(" 35000.50 ")).to eq(BigDecimal("35000.50"))
        expect(described_class.to_decimal(42)).to eq(BigDecimal("42"))
        expect(described_class.to_decimal(BigDecimal("1.234"))).to eq(BigDecimal("1.234"))

        [
          nil, "", "   ", "abc", "12.34abc", true, false, [], {},
          Float::NAN, Float::INFINITY, -Float::INFINITY,
          BigDecimal("NaN"), BigDecimal("Infinity"), -BigDecimal("Infinity"),
          "NaN", "Infinity", "-Infinity"
        ].each do |unsafe_input|
          expect(described_class.to_decimal(unsafe_input)).to eq(BigDecimal("0"))
        end
      end
    end

    describe ".parse_strict_minor" do
      it "returns exact integers only for finite whole numbers" do
        expect(described_class.parse_strict_minor(0)).to eq(0)
        expect(described_class.parse_strict_minor(35_000)).to eq(35_000)
        expect(described_class.parse_strict_minor(-500)).to eq(-500)
        expect(described_class.parse_strict_minor(35_000.0)).to eq(35_000)
        expect(described_class.parse_strict_minor(BigDecimal("35000.00"))).to eq(35_000)
        expect(described_class.parse_strict_minor("35000")).to eq(35_000)
        expect(described_class.parse_strict_minor(" 35000.00 ")).to eq(35_000)
        expect(described_class.parse_strict_minor("-120.0")).to eq(-120)
      end

      it "returns nil for fractional, malformed, non-numeric, or non-finite inputs" do
        [
          nil, "", "   ", "35000.99", "35000.01", "35000abc", "35_000", "35000.",
          35_000.99, BigDecimal("35000.5"), true, false, [], {},
          Float::NAN, Float::INFINITY, -Float::INFINITY,
          BigDecimal("NaN"), BigDecimal("Infinity"), "NaN", "Infinity"
        ].each do |invalid_value|
          expect(described_class.parse_strict_minor(invalid_value)).to be_nil
        end
      end
    end

    describe ".minor_to_decimal and explicit ROUND_HALF_UP boundaries" do
      it "returns exact BigDecimal values and rounds half-cent ties up across currencies" do
        expect(described_class.minor_to_decimal(1_999, "usd")).to eq(BigDecimal("19.99"))
        expect(described_class.minor_to_decimal(1_999, "usd")).to be_a(BigDecimal)
        expect(described_class.minor_to_decimal(10_000, "mmk")).to eq(BigDecimal("10000"))
        expect(described_class.minor_to_decimal(500, "jpy")).to eq(BigDecimal("500"))
        expect(described_class.minor_to_decimal(1_500, "kwd")).to eq(BigDecimal("1.5"))

        # Explicit ROUND_HALF_UP half-cent tie checks (even ties round up, not to even)
        expect(described_class.major_to_minor("0.005", "usd")).to eq(1)
        expect(described_class.major_to_minor("0.015", "usd")).to eq(2)
        expect(described_class.major_to_minor("0.025", "usd")).to eq(3)
        expect(described_class.major_to_minor(19.99, "usd")).to eq(1_999)
        expect(described_class.major_to_minor(0.29, "usd")).to eq(29)
        expect(described_class.major_to_minor("2.5", "mmk")).to eq(3)
        expect(described_class.major_to_minor("2.5", "jpy")).to eq(3)
        expect(described_class.major_to_minor("0.0025", "kwd")).to eq(3)

        expect(described_class.from_micros("25000", "usd")).to eq(3)
        expect(described_class.from_milliunits("25", "usd")).to eq(3)
        expect(described_class.calculate_percentage_discount(5, 50)).to eq(3)
        expect(described_class.format_major("0.025", "usd")).to eq("USD 0.03")
      end

      it "safely rejects non-finite inputs in from_units_and_nanos" do
        expect(described_class.from_units_and_nanos(Float::NAN, 500_000_000, "usd")).to eq(0)
        expect(described_class.from_units_and_nanos(10, Float::INFINITY, "usd")).to eq(0)
        expect(described_class.from_units_and_nanos("Infinity", 0, "usd")).to eq(0)
        expect(described_class.from_units_and_nanos(BigDecimal("NaN"), 0, "usd")).to eq(0)
      end
    end
  end

  describe "Payment model invariants and database constraints" do
    it "normalizes currencies to lowercase across all payment models" do
      product = create(:payment_product, currency: " USD ", interval: nil)
      expect(product.currency).to eq("usd")

      purchase = create(:payment_purchase, product: product, currency: " SGD ")
      expect(purchase.currency).to eq("sgd")

      subscription = create(:payment_subscription, currency: " USD ")
      expect(subscription.currency).to eq("usd")

      coupon = create(:payment_coupon, currency: " MMK ", coupon_type: :fixed, amount: 5_000)
      expect(coupon.currency).to eq("mmk")

      pct_coupon = create(:payment_coupon, currency: "   ", coupon_type: :percentage, amount: 10)
      expect(pct_coupon.currency).to be_nil

      user_coupon = create(:payment_user_coupon, currency: " USD ")
      expect(user_coupon.currency).to eq("usd")
    end

    it "rejects non-integer and negative monetary amounts on models" do
      expect(build(:payment_product, unit_amount: 10.5)).not_to be_valid
      expect(build(:payment_product, unit_amount: -100)).not_to be_valid

      expect(build(:payment_purchase, unit_amount: 10.5)).not_to be_valid
      expect(build(:payment_purchase, amount_received: -1)).not_to be_valid
      expect(build(:payment_purchase, amount_received: 10.5)).not_to be_valid
      expect(build(:payment_purchase, amount_capturable: -1)).not_to be_valid
      expect(build(:payment_purchase, currency: "us")).not_to be_valid

      expect(build(:payment_coupon, amount: 10.5)).not_to be_valid
      expect(build(:payment_coupon, max_usage: -1)).not_to be_valid
      expect(build(:payment_coupon, max_usage_per_user: -1)).not_to be_valid
      expect(build(:payment_coupon, used_count: -1)).not_to be_valid

      expect(build(:payment_user_coupon, discount_amount: 10.5)).not_to be_valid
      expect(build(:payment_user_coupon, currency: "us")).not_to be_valid
    end

    it "enforces UserCoupon discount arithmetic and unique (coupon_id, payment_id, payment_type)" do
      expect(
        build(:payment_user_coupon, original_amount: 1_000, discount_amount: 1_200, final_amount: 0)
      ).not_to be_valid
      expect(
        build(:payment_user_coupon, original_amount: 1_000, discount_amount: 200, final_amount: 900)
      ).not_to be_valid

      existing = create(:payment_user_coupon, original_amount: 1_000, discount_amount: 200, final_amount: 800)
      duplicate = build(
        :payment_user_coupon,
        coupon: existing.coupon,
        user: existing.user,
        product: existing.product,
        payment_id: existing.payment_id,
        payment_type: existing.payment_type
      )
      expect(duplicate).not_to be_valid
    end

    it "rejects subscriptions where current_period_end precedes current_period_start" do
      now = Time.current
      sub = build(:payment_subscription, current_period_start: now, current_period_end: now - 1.minute)
      expect(sub).not_to be_valid
      expect(sub.errors[:current_period_end]).to be_present
    end

    it "enforces PostgreSQL check constraints even when bypassing ActiveRecord validations" do
      purchase = create(:payment_purchase, unit_amount: 1_000, amount_received: 1_000)
      expect do
        ActiveRecord::Base.transaction(requires_new: true) do
          purchase.update_columns(amount_received: -50)
        end
      end.to raise_error(ActiveRecord::StatementInvalid)

      user_coupon = create(:payment_user_coupon, original_amount: 1_000, discount_amount: 200, final_amount: 800)
      expect do
        ActiveRecord::Base.transaction(requires_new: true) do
          user_coupon.update_columns(final_amount: 500)
        end
      end.to raise_error(ActiveRecord::StatementInvalid)

      subscription = create(:payment_subscription, quantity: 1, interval_count: 1)
      expect do
        ActiveRecord::Base.transaction(requires_new: true) do
          subscription.update_columns(quantity: 0)
        end
      end.to raise_error(ActiveRecord::StatementInvalid)
    end
  end

  describe "Free and 100%-off coupon checkout atomicity and revenue accuracy" do
    let(:user) { create(:user) }
    let(:token) { jwt_for(user) }
    let(:headers) { authorization_headers(token) }
    let(:product) { create(:payment_product, interval: nil, unit_amount: 2_500, currency: "usd") }

    before do
      allow(CacheService).to receive(:read).and_return(token)
      allow(CacheService).to receive(:write)
      grant_permissions(user, IamConstants::Resource::PAYMENT_PAYMENTS, :create, :read)
    end

    it "rolls back purchase and access completely when coupon usage is exhausted inside the transaction" do
      coupon = create(:payment_coupon, coupon_type: :percentage, amount: 100, code: "ONCE100", max_usage: 1, used_count: 0)

      # Simulate concurrent exhaustion after initial CouponService.validate succeeds.
      allow(CouponService).to receive(:validate).and_return(
        valid: true,
        coupon: coupon,
        original_amount: product.unit_amount,
        discount_amount: product.unit_amount,
        final_amount: 0,
        currency: product.currency
      )
      coupon.update_column(:used_count, 1)

      expect do
        post "/v1/payment/session",
             params: { product_id: product.id, coupon_code: "ONCE100" },
             headers: headers
      end.not_to change(Payment::Purchase, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(false)
      expect(Payment::UserCoupon.count).to eq(0)
    end

    it "records unit_amount 0 and amount_received 0 so Analytics reports $0.00 revenue" do
      coupon = create(:payment_coupon, coupon_type: :percentage, amount: 100, code: "FREEALL100")

      post "/v1/payment/session",
           params: { product_id: product.id, coupon_code: "FREEALL100" },
           headers: headers

      expect(response).to have_http_status(:ok)
      purchase = Payment::Purchase.find_by!(user: user, product: product)
      expect(purchase.unit_amount).to eq(0)
      expect(purchase.amount_received).to eq(0)
      expect(purchase.amount_capturable).to eq(0)
      expect(purchase.metadata.coupon_id).to eq(coupon.id)

      redemption = Payment::UserCoupon.find_by!(coupon: coupon, user: user, payment_id: purchase.id)
      expect(redemption.original_amount).to eq(2_500)
      expect(redemption.discount_amount).to eq(2_500)
      expect(redemption.final_amount).to eq(0)

      overview = AnalyticsService::Overview.call(period: AnalyticsConstants::Period::THIRTY_DAYS)
      expect(overview[:kpis][:total_revenue]).to eq(0.0)
      expect(overview[:kpis][:period_revenue]).to eq(0.0)
      expect(overview[:kpis][:period_discounts]).to eq(25.0)
    end
  end

  describe "Stripe fail-closed coupon sync and Session IDOR protection" do
    let(:user_a) { create(:user, stripe_customer_id: "cus_user_a") }
    let(:user_b) { create(:user, stripe_customer_id: "cus_user_b") }
    let(:product) { create(:payment_product, interval: nil, unit_amount: 2_000, currency: "usd") }

    it "aborts checkout without calling Stripe::Checkout::Session.create when coupon sync fails" do
      service = Payment::Providers::Stripe.new
      coupon = create(:payment_coupon, coupon_type: :percentage, amount: 25, code: "FAILSYNC25", provider_coupon_id: nil)

      allow(CouponService).to receive(:ensure_stripe_coupon).with(coupon).and_return(nil)
      expect(Stripe::Checkout::Session).not_to receive(:create)

      result = service.create_checkout_session(
        user_id: user_a.id,
        product_id: product.id,
        coupon: coupon
      )

      expect(result[:error]).to eq(MessageService::Payment.t(MessageService::Payment::COUPON_SYNC_FAILED))
    end

    it "returns 404 and skips fulfillment when User B inspects User A's Stripe Checkout session" do
      token_b = jwt_for(user_b)
      allow(CacheService).to receive(:read).and_return(token_b)
      allow(CacheService).to receive(:write)
      grant_permissions(user_b, IamConstants::Resource::PAYMENT_PAYMENTS, :read)

      stripe_session = OpenStruct.new(
        id: "cs_user_a_secret",
        status: "complete",
        payment_status: "paid",
        mode: "payment",
        customer: "cus_user_a",
        payment_intent: "pi_user_a_secret",
        metadata: { "user_id" => user_a.id, "product_id" => product.id }
      )
      allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_user_a_secret").and_return(stripe_session)
      expect(Stripe::PaymentIntent).not_to receive(:retrieve)

      get "/v1/payment/session/cs_user_a_secret", headers: authorization_headers(token_b)

      expect(response).to have_http_status(:not_found)
      expect(Payment::Purchase.count).to eq(0)
      expect(AccessService.has_access?(user_id: user_a.id, product_id: product.id)).to be(false)
      expect(AccessService.has_access?(user_id: user_b.id, product_id: product.id)).to be(false)
    end
  end

  describe "Stripe webhooks: async payment, refunds, disputes, and out-of-order guards" do
    let(:service) { Payment::Providers::Stripe.new }
    let(:user) { create(:user, stripe_customer_id: "cus_wh_1") }
    let(:other_user) { create(:user, stripe_customer_id: "cus_wh_2") }
    let(:product) { create(:payment_product, interval: nil, unit_amount: 10_000, currency: "usd") }

    before do
      allow(NotificationService::Center).to receive(:payment_success)
      allow(NotificationService::Center).to receive(:payment_failed)
    end

    it "fulfills checkout.session.async_payment_succeeded events" do
      pi = OpenStruct.new(
        id: "pi_async_ok_1",
        amount: 10_000,
        currency: "usd",
        status: "succeeded",
        latest_charge: "ch_async_ok_1",
        customer: user.stripe_customer_id,
        client_secret: "sec_async",
        amount_received: 10_000,
        amount_capturable: 0,
        created: Time.current.to_i,
        payment_method: nil,
        metadata: {}
      )
      allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_async_ok_1").and_return(pi)

      event = OpenStruct.new(
        id: "evt_async_ok_1",
        type: PaymentConstants::StripeEvent::CHECKOUT_SESSION_ASYNC_PAYMENT_SUCCEEDED,
        data: OpenStruct.new(
          object: OpenStruct.new(
            id: "cs_async_ok_1",
            mode: "payment",
            payment_status: "paid",
            customer: user.stripe_customer_id,
            payment_intent: "pi_async_ok_1",
            metadata: { user_id: user.id, product_id: product.id }
          )
        )
      )
      allow(service).to receive(:normalize_webhook_event).and_return(event)

      expect(service.supported_webhook_event?(PaymentConstants::StripeEvent::CHECKOUT_SESSION_ASYNC_PAYMENT_SUCCEEDED)).to be(true)
      expect(service.process_webhook(event)[:status]).to eq(200)

      purchase = Payment::Purchase.find_by!(provider_payment_id: "pi_async_ok_1")
      expect(purchase).to be_succeeded
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(true)
    end

    it "handles partial and full charge.refunded webhooks with accurate access and net Analytics revenue" do
      purchase = create(
        :payment_purchase,
        user: user,
        product: product,
        provider_payment_id: "pi_ref_1",
        provider_charge_id: "ch_ref_1",
        unit_amount: 10_000,
        amount_received: 10_000,
        status: PaymentConstants::PurchaseStatus::SUCCEEDED
      )
      AccessService.grant(user_id: user.id, product_id: product.id)

      # Partial refund of $30.00 -> net $70.00, access preserved
      partial_event = OpenStruct.new(
        id: "evt_refund_partial",
        type: PaymentConstants::StripeEvent::CHARGE_REFUNDED,
        data: OpenStruct.new(
          object: OpenStruct.new(
            id: "ch_ref_1",
            payment_intent: "pi_ref_1",
            amount: 10_000,
            amount_refunded: 3_000,
            refunded: false
          )
        )
      )
      allow(service).to receive(:normalize_webhook_event).and_return(partial_event)
      service.process_webhook(partial_event)

      purchase.reload
      expect(purchase).to be_succeeded
      expect(purchase).to be_refunded
      expect(purchase.amount_received).to eq(7_000)
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(true)

      partial_overview = AnalyticsService::Overview.call(period: AnalyticsConstants::Period::THIRTY_DAYS)
      expect(partial_overview[:kpis][:total_revenue]).to eq(70.0)
      expect(partial_overview[:kpis][:period_revenue]).to eq(70.0)
      expect(partial_overview[:breakdowns][:revenue_by_currency]).to eq({ "usd" => 70.0 })
      expect(partial_overview[:time_series].sum { |point| point[:revenue] }).to eq(70.0)

      # Full refund of $100.00 -> canceled, amount_received 0, access revoked, $0.00 revenue
      full_event = OpenStruct.new(
        id: "evt_refund_full",
        type: PaymentConstants::StripeEvent::CHARGE_REFUNDED,
        data: OpenStruct.new(
          object: OpenStruct.new(
            id: "ch_ref_1",
            payment_intent: "pi_ref_1",
            amount: 10_000,
            amount_refunded: 10_000,
            refunded: true
          )
        )
      )
      allow(service).to receive(:normalize_webhook_event).and_return(full_event)
      service.process_webhook(full_event)

      purchase.reload
      expect(purchase).to be_canceled
      expect(purchase).to be_refunded
      expect(purchase.canceled_at).to be_present
      expect(purchase.amount_received).to eq(0)
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(false)

      full_overview = AnalyticsService::Overview.call(period: AnalyticsConstants::Period::THIRTY_DAYS)
      expect(full_overview[:kpis][:total_revenue]).to eq(0.0)
      expect(full_overview[:kpis][:period_revenue]).to eq(0.0)
    end

    it "handles charge.dispute.created by canceling purchase, recording disputed metadata, and revoking access" do
      purchase = create(
        :payment_purchase,
        user: user,
        product: product,
        provider_payment_id: "pi_disp_1",
        provider_charge_id: "ch_disp_1",
        unit_amount: 10_000,
        amount_received: 10_000,
        status: PaymentConstants::PurchaseStatus::SUCCEEDED
      )
      AccessService.grant(user_id: user.id, product_id: product.id)

      dispute_event = OpenStruct.new(
        id: "evt_dispute_1",
        type: PaymentConstants::StripeEvent::CHARGE_DISPUTE_CREATED,
        data: OpenStruct.new(
          object: OpenStruct.new(
            id: "dp_1",
            charge: "ch_disp_1",
            payment_intent: "pi_disp_1",
            reason: "fraudulent"
          )
        )
      )
      allow(service).to receive(:normalize_webhook_event).and_return(dispute_event)
      service.process_webhook(dispute_event)

      purchase.reload
      expect(purchase).to be_canceled
      expect(purchase).to be_refunded
      expect(purchase.amount_received).to eq(0)
      expect(purchase.metadata.failure_code).to eq("disputed")
      expect(purchase.metadata.failure_message).to eq("Charge disputed: fraudulent")
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(false)
    end

    it "never downgrades a succeeded purchase on out-of-order payment_intent.payment_failed" do
      purchase = create(
        :payment_purchase,
        user: user,
        product: product,
        provider_payment_id: "pi_already_paid",
        unit_amount: 10_000,
        amount_received: 10_000,
        status: PaymentConstants::PurchaseStatus::SUCCEEDED
      )

      failed_event = OpenStruct.new(
        id: "evt_late_fail",
        type: PaymentConstants::StripeEvent::PAYMENT_INTENT_PAYMENT_FAILED,
        data: OpenStruct.new(
          object: OpenStruct.new(
            id: "pi_already_paid",
            status: "requires_payment_method",
            amount: 10_000,
            currency: "usd",
            customer: user.stripe_customer_id,
            amount_received: 0,
            amount_capturable: 0,
            metadata: { user_id: user.id, product_id: product.id },
            last_payment_error: OpenStruct.new(code: "card_declined", message: "Declined")
          )
        )
      )
      allow(service).to receive(:normalize_webhook_event).and_return(failed_event)
      service.process_webhook(failed_event)

      expect(purchase.reload).to be_succeeded
      expect(purchase.amount_received).to eq(10_000)
      expect(NotificationService::Center).not_to have_received(:payment_failed)
    end

    it "never re-promotes a refunded Stripe purchase on checkout replay" do
      purchase = create(
        :payment_purchase,
        user: user,
        product: product,
        provider_payment_id: "pi_refunded_replay",
        unit_amount: 10_000,
        amount_received: 0,
        status: PaymentConstants::PurchaseStatus::CANCELED,
        refunded_at: 1.hour.ago,
        canceled_at: 1.hour.ago
      )

      pi = OpenStruct.new(
        id: "pi_refunded_replay",
        amount: 10_000,
        currency: "usd",
        status: "succeeded",
        latest_charge: "ch_refunded_replay",
        customer: user.stripe_customer_id,
        client_secret: "sec_ref",
        amount_received: 10_000,
        amount_capturable: 0,
        created: Time.current.to_i,
        payment_method: nil,
        metadata: {}
      )
      allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_refunded_replay").and_return(pi)

      session = OpenStruct.new(
        id: "cs_refunded_replay",
        mode: "payment",
        payment_status: "paid",
        customer: user.stripe_customer_id,
        payment_intent: "pi_refunded_replay",
        metadata: { user_id: user.id, product_id: product.id }
      )
      service.send(:handle_checkout_completed, session)

      expect(purchase.reload).to be_canceled
      expect(purchase.amount_received).to eq(0)
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(false)
    end
  end

  describe "App Store, Google Play, and AccessService.revoke_if_unentitled hardening" do
    let(:user) { create(:user) }
    let(:other_user) { create(:user) }
    let(:product) { create(:payment_product, :omnichannel, interval: "month", unit_amount: 1_999, currency: "usd") }
    let(:one_time_apple) { create(:payment_product, :app_store, interval: nil, unit_amount: 999, currency: "usd") }
    let(:one_time_play) { create(:payment_product, :google_play, interval: nil, unit_amount: 999, currency: "usd") }

    it "preserves access in AccessService.revoke_if_unentitled when another active subscription or valid purchase exists" do
      sub_stripe = create(:payment_subscription, user: user, product: product, provider: PaymentConstants::Provider::STRIPE, status: "active")
      sub_apple = create(
        :payment_subscription,
        user: user,
        product: product,
        provider: PaymentConstants::Provider::APP_STORE,
        provider_subscription_item_id: nil,
        provider_price_id: nil,
        status: "active"
      )
      AccessService.grant(user_id: user.id, product_id: product.id, expires_at: 30.days.from_now)

      sub_stripe.update!(status: PaymentConstants::SubscriptionStatus::CANCELED)
      AccessService.revoke_if_unentitled(
        user_id: user.id,
        product_id: product.id,
        excluding_subscription_id: sub_stripe.id
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(true)

      sub_apple.update!(status: PaymentConstants::SubscriptionStatus::CANCELED)
      AccessService.revoke_if_unentitled(
        user_id: user.id,
        product_id: product.id,
        excluding_subscription_id: sub_apple.id
      )
      expect(AccessService.has_access?(user_id: user.id, product_id: product.id)).to be(false)
    end

    it "rejects replaying a refunded App Store purchase and blocks cross-user webhook overwrites" do
      apple_chain = build_apple_jws_chain
      provider = Payment::Providers::AppStore.new
      allow(provider).to receive(:trusted_root_certificates).and_return([ apple_chain[:root_cert] ])

      create(
        :payment_purchase,
        user: user,
        product: one_time_apple,
        provider: PaymentConstants::Provider::APP_STORE,
        provider_payment_id: "tx_apple_refunded_1",
        status: PaymentConstants::PurchaseStatus::CANCELED,
        refunded_at: 1.hour.ago,
        amount_received: 0
      )

      jws = sign_apple_jws(
        {
          transactionId: "tx_apple_refunded_1",
          originalTransactionId: "tx_apple_refunded_1",
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          productId: one_time_apple.app_store_product_id,
          purchaseDate: Time.current.to_i * 1000,
          price: 9990,
          currency: "USD"
        },
        chain: apple_chain
      )

      expect do
        provider.verify_purchase(user: user, product: one_time_apple, receipt_data: jws)
      end.to raise_error(Payment::Providers::Error::Verification, /refunded/i)
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_apple.id)).to be(false)

      # Ownership mismatch guard on webhook subscription active
      existing_sub = create(
        :payment_subscription,
        user: user,
        product: product,
        provider: PaymentConstants::Provider::APP_STORE,
        provider_subscription_id: "orig_owned_by_a",
        provider_subscription_item_id: nil,
        provider_price_id: nil
      )
      allow(provider).to receive(:resolve_webhook_user_and_product).and_return([ other_user, product ])
      provider.send(
        :handle_webhook_subscription_active,
        transaction: {
          "transactionId" => "tx_owned_by_a_2",
          "originalTransactionId" => "orig_owned_by_a",
          "purchaseDate" => Time.current.to_i * 1000,
          "expiresDate" => 30.days.from_now.to_i * 1000
        },
        bundle_id: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
        notification_type: PaymentConstants::AppStoreNotificationType::DID_RENEW,
        subtype: nil
      )
      expect(existing_sub.reload.user_id).to eq(user.id)
    end

    it "rejects replaying a refunded Google Play purchase and prevents refunded RTDN re-promotion" do
      provider = Payment::Providers::GooglePlay.new
      allow(provider).to receive(:fetch_access_token!).and_return("ya29.token")

      refunded_purchase = create(
        :payment_purchase,
        user: user,
        product: one_time_play,
        provider: PaymentConstants::Provider::GOOGLE_PLAY,
        provider_payment_id: "GPA.REFUNDED-1",
        status: PaymentConstants::PurchaseStatus::CANCELED,
        refunded_at: 1.hour.ago,
        amount_received: 0,
        payment_method_details: { "order_id" => "GPA.REFUNDED-1", "purchase_token" => "tok_refunded_1" }
      )

      allow(provider).to receive(:perform_http_request).and_return(
        build_http_response(
          code: 200,
          body: {
            orderId: "GPA.REFUNDED-1",
            purchaseState: 0,
            acknowledgementState: 1,
            priceAmountMicros: "-5000000",
            priceCurrencyCode: "USD"
          }
        )
      )

      expect do
        provider.verify_purchase(
          user: user,
          product: one_time_play,
          purchase_token: "tok_refunded_1",
          package_name: AppConfig::GOOGLE_PLAY_PACKAGE_NAME
        )
      end.to raise_error(Payment::Providers::Error::Verification, /refunded/i)

      # RTDN replay must not re-promote refunded purchase
      provider.send(
        :handle_one_time_rtdn,
        notification: { "purchaseToken" => "tok_refunded_1", "sku" => one_time_play.google_play_product_id },
        event_type: PaymentConstants::GooglePlayNotificationType::ONE_TIME_PRODUCT_PURCHASED,
        package_name: AppConfig::GOOGLE_PLAY_PACKAGE_NAME
      )
      expect(refunded_purchase.reload).to be_canceled
      expect(AccessService.has_access?(user_id: user.id, product_id: one_time_play.id)).to be(false)

      # Negative provider price falls back cleanly to product unit_amount
      amount, currency = provider.send(
        :resolve_one_time_amount_and_currency,
        { "priceAmountMicros" => "-5000000", "priceCurrencyCode" => "USD" },
        one_time_play
      )
      expect([ amount, currency ]).to eq([ one_time_play.unit_amount, one_time_play.currency ])
    end
  end

  describe Ai::CostCalculator do
    it "safely returns 0.0 for NaN, Infinity, or malformed audio_seconds and settings" do
      allow(SettingService).to receive(:get).and_return("not_a_number")

      [ Float::NAN, Float::INFINITY, -Float::INFINITY, "invalid", nil, -10 ].each do |bad_seconds|
        expect(
          described_class.calculate_transcription(
            provider: "gemini",
            model: "gemini-3.5-transcribe-live",
            audio_seconds: bad_seconds
          )
        ).to eq(0.0)
      end

      expect(described_class.calculate_transcription(provider: "azure", model: "azure-speech", audio_seconds: 60)).to eq(0.0)
      expect(described_class.calculate_tts(provider: "azure", characters: 1_000)).to eq(0.0)
    end
  end

  describe "Stripe disable webhook race guard" do
    it "ignores inactive Stripe price/product webhooks after disabling Stripe on a hybrid product" do
      hybrid = create(:payment_product, :omnichannel)
      old_stripe_product_id = hybrid.stripe_product_id
      old_stripe_price_id = hybrid.stripe_price_id
      allow(Stripe::Product).to receive(:update)
      allow(Stripe::Price).to receive(:update)

      result = Payment::Providers::Client.update_product(hybrid.id, enable_stripe: false)
      expect(result[:error]).to be_nil
      expect(hybrid.reload.available_on_stripe?).to be(false)
      expect(hybrid.stripe_product_id).to be_nil
      expect(hybrid.stripe_price_id).to be_nil
      expect(Stripe::Product).to have_received(:update).with(old_stripe_product_id, active: false)
      expect(Stripe::Price).to have_received(:update).with(old_stripe_price_id, active: false)

      inactive_stripe_product = instance_double(
        "Stripe::Product",
        id: old_stripe_product_id,
        active: false,
        name: hybrid.name,
        description: hybrid.description,
        default_price: old_stripe_price_id,
        metadata: { code: hybrid.code }
      )
      inactive_stripe_price = instance_double(
        "Stripe::Price",
        id: old_stripe_price_id,
        product: old_stripe_product_id,
        active: false,
        unit_amount: hybrid.unit_amount,
        currency: hybrid.currency,
        recurring: instance_double("Stripe::Price::Recurring", interval: hybrid.interval)
      )
      allow(Stripe::Product).to receive(:retrieve).with(old_stripe_product_id).and_return(inactive_stripe_product)
      allow(Stripe::Price).to receive(:retrieve).with(old_stripe_price_id).and_return(inactive_stripe_price)

      stripe_provider = Payment::Providers::Stripe.new
      expect do
        stripe_provider.send(:handle_product_updated, inactive_stripe_product)
        stripe_provider.send(:handle_price_updated, inactive_stripe_price)
      end.not_to change { Payment::Product.with_discarded.count }

      expect(hybrid.reload).not_to be_discarded
      expect(hybrid.active).to be(true)
      expect(hybrid.available_on_google_play?).to be(true)
      expect(hybrid.available_on_app_store?).to be(true)
    end
  end
end
