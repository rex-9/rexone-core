require "rails_helper"

RSpec.describe Payment::Purchase, type: :model do
  it "validates its provider identifier and amount" do
    expect(build(:payment_purchase)).to be_valid
    expect(build(:payment_purchase, provider_payment_id: nil)).not_to be_valid
    expect(build(:payment_purchase, unit_amount: -1)).not_to be_valid
  end

  it "exposes success, pending, and failure states" do
    purchase = build(:payment_purchase, status: "succeeded")
    expect(purchase).to be_paid
    purchase.status = "processing"
    expect(purchase).to be_pending
    purchase.status = "canceled"
    expect(purchase).to be_failed
  end

  it "syncs mutable fields from a Stripe payment intent" do
    purchase = create(:payment_purchase, status: "processing")
    intent = OpenStruct.new(
      status: "succeeded", amount: 1_000, currency: "usd",
      amount_received: 1_000, amount_capturable: 0,
      client_secret: "secret", metadata: { "order_id" => "1" }
    )
    purchase.sync_with_payment_intent(intent)
    expect(purchase.reload).to have_attributes(
      status: "succeeded", unit_amount: 1_000, currency: "usd",
      amount_received: 1_000, client_secret: "secret"
    )
    expect(purchase.paid_at).to be_present
  end

  it "marks lifecycle timestamps" do
    purchase = create(:payment_purchase, status: "requires_payment_method")
    purchase.mark_as_processing!
    expect(purchase.processing_at).to be_present
    purchase.mark_as_succeeded!
    expect(purchase.paid_at).to be_present
    purchase.mark_as_canceled!
    expect(purchase.canceled_at).to be_present
  end

  it "displays store labels for IAP purchases when payment_method_id is blank" do
    app_store_purchase = build(:payment_purchase, provider: PaymentConstants::Provider::APP_STORE, payment_method_id: nil)
    google_play_purchase = build(:payment_purchase, provider: PaymentConstants::Provider::GOOGLE_PLAY, payment_method_id: nil)
    stripe_purchase = build(:payment_purchase, provider: PaymentConstants::Provider::STRIPE, payment_method_id: nil)

    expect(app_store_purchase.payment_method_display).to eq("Apple App Store")
    expect(google_play_purchase.payment_method_display).to eq("Google Play")
    expect(stripe_purchase.payment_method_display).to eq("Unknown")
  end

  it "formats display_price via MoneyService across zero-, two-, and three-decimal currencies" do
    expect(build(:payment_purchase, unit_amount: 999, currency: "usd").display_price).to eq("USD 9.99")
    expect(build(:payment_purchase, unit_amount: 129_900, currency: "usd").display_price).to eq("USD 1,299.00")
    expect(build(:payment_purchase, unit_amount: 10_000, currency: "mmk").display_price).to eq("MMK 10,000")
    expect(build(:payment_purchase, unit_amount: 500, currency: "jpy").display_price).to eq("JPY 500")
    expect(build(:payment_purchase, unit_amount: 1_500, currency: "kwd").display_price).to eq("KWD 1.500")
  end
end
