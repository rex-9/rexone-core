# frozen_string_literal: true

require "rails_helper"

RSpec.describe AnalyticsService::Overview, type: :service do
  describe "#call" do
    it "returns calculated KPIs, time-series data, and breakdowns for 30d default" do
      user = create(:user)
      product = create(:payment_product, unit_amount: 5000)
      create(:payment_purchase, user: user, product: product, unit_amount: 5000, status: PaymentConstants::PurchaseStatus::SUCCEEDED)
      create(:payment_subscription, user: user, product: product, status: PaymentConstants::SubscriptionStatus::ACTIVE, unit_amount: 5000, interval: PaymentConstants::BillingInterval::MONTH)
      room = create(:chat_room, user: user)
      create(:chat_message, room: room, role: AiConstants::ChatRole::USER, content: "Hello AI")
      create(:chat_message, room: room, role: AiConstants::ChatRole::ASSISTANT, content: "Hello human")
      create(:log_client, user: user, platform: "web", severity: "error")
      create(:feedback, user: user, rating: 5)

      result = described_class.call(period: "30d")

      expect(result[:period]).to eq(AnalyticsConstants::Period::THIRTY_DAYS)
      expect(result[:grain]).to eq(AnalyticsConstants::Grain::DAILY)
      expect(result[:kpis][:total_users]).to be >= 1
      expect(result[:kpis][:new_users]).to be >= 1
      expect(result[:kpis][:total_revenue]).to eq(100.0) # $50 one-time + $50 recurring
      expect(result[:kpis][:period_revenue]).to eq(100.0) # $50 one-time + $50 recurring
      expect(result[:kpis][:period_purchases]).to eq(1)
      expect(result[:kpis][:active_subscriptions]).to eq(1)
      expect(result[:kpis][:total_messages]).to eq(2)
      expect(result[:kpis][:user_messages]).to eq(1)
      expect(result[:kpis][:ai_messages]).to eq(1)
      expect(result[:kpis][:unresolved_errors]).to eq(1)
      expect(result[:kpis][:period_feedbacks]).to eq(1)

      expect(result[:time_series]).to be_an(Array)
      expect(result[:time_series].size).to be >= 28

      expect(result[:breakdowns][:subscriptions_by_interval]).to eq({ "month" => 1 })
      expect(result[:breakdowns][:feedback_ratings]).to eq({ 5 => 1 })
      expect(result[:breakdowns][:errors_by_platform]).to eq({ "web" => 1 })
      expect(result[:breakdowns][:revenue_by_currency]).to eq({ "usd" => 100.0 })
    end

    it "keeps non-USD revenue and discounts out of USD KPIs and reports each currency accurately in revenue_by_currency" do
      user = create(:user)
      usd_product = create(:payment_product, unit_amount: 5_000, currency: PaymentConstants::Currency::USD)
      mmk_product = create(:payment_product, unit_amount: 35_000, currency: PaymentConstants::Currency::MMK)

      usd_purchase = create(
        :payment_purchase,
        user: user,
        product: usd_product,
        unit_amount: 5_000,
        currency: PaymentConstants::Currency::USD,
        status: PaymentConstants::PurchaseStatus::SUCCEEDED
      )
      mmk_purchase = create(
        :payment_purchase,
        user: user,
        product: mmk_product,
        unit_amount: 35_000,
        currency: PaymentConstants::Currency::MMK,
        status: PaymentConstants::PurchaseStatus::SUCCEEDED
      )

      coupon = create(:payment_coupon, coupon_type: :percentage, amount: 20, currency: nil)
      create(
        :payment_user_coupon,
        coupon: coupon,
        user: user,
        product: usd_product,
        payment_id: usd_purchase.id,
        payment_type: :purchase,
        original_amount: 5_000,
        discount_amount: 1_000,
        final_amount: 4_000,
        currency: PaymentConstants::Currency::USD
      )
      create(
        :payment_user_coupon,
        coupon: coupon,
        user: user,
        product: mmk_product,
        payment_id: mmk_purchase.id,
        payment_type: :purchase,
        original_amount: 35_000,
        discount_amount: 7_000,
        final_amount: 28_000,
        currency: PaymentConstants::Currency::MMK
      )

      result = described_class.call(period: AnalyticsConstants::Period::THIRTY_DAYS)

      expect(result[:kpis][:total_revenue]).to eq(50.0)
      expect(result[:kpis][:period_revenue]).to eq(50.0)
      expect(result[:kpis][:period_discounts]).to eq(10.0)
      expect(result[:kpis][:period_purchases]).to eq(2)
      expect(result[:kpis][:coupons_used]).to eq(2)

      time_series_revenue = result[:time_series].sum { |point| point[:revenue] }
      time_series_discounts = result[:time_series].sum { |point| point[:discounts] }
      expect(time_series_revenue).to eq(50.0)
      expect(time_series_discounts).to eq(10.0)

      expect(result[:breakdowns][:revenue_by_currency]).to eq({
        "usd" => 50.0,
        "mmk" => 35_000.0
      })
    end

    it "supports hourly grain for today and yesterday" do
      today_result = described_class.call(period: AnalyticsConstants::Period::TODAY)
      expect(today_result[:grain]).to eq(AnalyticsConstants::Grain::HOURLY)

      yesterday_result = described_class.call(period: AnalyticsConstants::Period::YESTERDAY)
      expect(yesterday_result[:grain]).to eq(AnalyticsConstants::Grain::HOURLY)
    end
  end
end
