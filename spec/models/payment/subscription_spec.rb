require "rails_helper"

RSpec.describe Payment::Subscription, type: :model do
  it "validates identity and status" do
    expect(build(:payment_subscription)).to be_valid
    expect(build(:payment_subscription, provider_subscription_id: nil)).not_to be_valid
    expect(build(:payment_subscription, status: nil)).not_to be_valid
  end

  it "validates its Stripe price snapshot shape" do
    expect(build(:payment_subscription, unit_amount: -1)).not_to be_valid
    expect(build(:payment_subscription, quantity: 0)).not_to be_valid
    expect(build(:payment_subscription, interval_count: 0)).not_to be_valid
    expect(build(:payment_subscription, interval: "quarter")).not_to be_valid
    expect(build(:payment_subscription, currency: "us")).not_to be_valid
    normalized = build(:payment_subscription, currency: "USD")
    expect(normalized).to be_valid
    expect(normalized.currency).to eq("usd")
  end

  it "reports cancellation, renewal, and expiry states" do
    subscription = build(:payment_subscription)
    expect(subscription).to be_active
    expect(subscription).to be_renewing
    expect(subscription).to be_cancelable

    subscription.cancel_at_period_end = true
    expect(subscription).to be_scheduled_for_cancellation
    expect(subscription).not_to be_renewing
    expect(subscription).not_to be_cancelable

    subscription.status = "canceled"
    expect(subscription).to be_ended
    expect(subscription).to be_expired

    app_store_sub = build(:payment_subscription, provider: PaymentConstants::Provider::APP_STORE, status: "active")
    google_play_sub = build(:payment_subscription, provider: PaymentConstants::Provider::GOOGLE_PLAY, status: "active")
    trialing_stripe_sub = build(:payment_subscription, provider: PaymentConstants::Provider::STRIPE, status: "trialing")
    expect(app_store_sub).not_to be_cancelable
    expect(google_play_sub).not_to be_cancelable
    expect(trialing_stripe_sub).to be_cancelable
  end

  it "formats display_price via MoneyService across zero-, two-, and three-decimal currencies" do
    expect(build(:payment_subscription, unit_amount: 999, currency: "usd").display_price).to eq("USD 9.99")
    expect(build(:payment_subscription, unit_amount: 129_900, currency: "usd").display_price).to eq("USD 1,299.00")
    expect(build(:payment_subscription, unit_amount: 10_000, currency: "mmk").display_price).to eq("MMK 10,000")
    expect(build(:payment_subscription, unit_amount: 500, currency: "jpy").display_price).to eq("JPY 500")
    expect(build(:payment_subscription, unit_amount: 1_500, currency: "kwd").display_price).to eq("KWD 1.500")
  end

  it "scopes active_or_trialing across providers while excluding canceled subscriptions" do
    active_stripe = create(:payment_subscription, provider: PaymentConstants::Provider::STRIPE, status: "active")
    trialing_apple = create(
      :payment_subscription,
      provider: PaymentConstants::Provider::APP_STORE,
      provider_subscription_item_id: nil,
      provider_price_id: nil,
      status: "trialing"
    )
    create(:payment_subscription, status: "canceled")

    expect(described_class.active_or_trialing).to contain_exactly(active_stripe, trialing_apple)
  end

  it "calculates renewal days without returning negative values" do
    travel_to(Time.zone.parse("2026-01-01 12:00:00")) do
      subscription = build(:payment_subscription, current_period_end: 2.2.days.from_now)
      expect(subscription.days_until_period_end).to eq(3)
      expect(subscription.days_until_renewal).to eq(3)

      subscription.current_period_end = 1.minute.ago
      expect(subscription.days_until_period_end).to eq(0)
    end
  end

  it "formats card details safely" do
    subscription = build(
      :payment_subscription,
      payment_method_id: "pm_1",
      payment_method_type: "card",
      payment_method_details: { "brand" => "visa", "last4" => "4242" }
    )
    expect(subscription.masked_card_number).to eq("**** **** **** 4242")
    expect(subscription.payment_method_display).to eq("Visa ending in 4242")
    expect(build(:payment_subscription).payment_method_display).to eq("Unknown")
    expect(build(:payment_subscription, provider: PaymentConstants::Provider::APP_STORE, payment_method_id: nil).payment_method_display).to eq("Apple App Store")
    expect(build(:payment_subscription, provider: PaymentConstants::Provider::GOOGLE_PLAY, payment_method_id: nil).payment_method_display).to eq("Google Play")
  end
end
