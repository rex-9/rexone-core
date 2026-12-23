FactoryBot.define do
  factory :payment_product, class: "Payment::Product" do
    sequence(:name) { |n| "Product #{n}" }
    sequence(:stripe_product_id) { |n| "prod_#{n}" }
    sequence(:stripe_price_id) { |n| "price_#{n}" }
    unit_amount { 1_000 }
    currency { "usd" }
    interval { "month" }
    active { true }

    trait :free do
      unit_amount { 0 }
      interval { nil }
      stripe_product_id { nil }
      stripe_price_id { nil }
      google_play_product_id { nil }
      app_store_product_id { nil }
    end

    trait :google_play do
      stripe_product_id { nil }
      stripe_price_id { nil }
      sequence(:google_play_product_id) { |n| "com.rexone.play_#{n}" }
    end

    trait :app_store do
      stripe_product_id { nil }
      stripe_price_id { nil }
      sequence(:app_store_product_id) { |n| "com.rexone.store_#{n}" }
    end

    trait :omnichannel do
      sequence(:stripe_product_id) { |n| "prod_omni_#{n}" }
      sequence(:stripe_price_id) { |n| "price_omni_#{n}" }
      sequence(:google_play_product_id) { |n| "com.rexone.omni.play_#{n}" }
      sequence(:app_store_product_id) { |n| "com.rexone.omni.store_#{n}" }
    end
  end

  factory :payment_subscription, class: "Payment::Subscription" do
    user
    association :product, factory: :payment_product
    provider { PaymentConstants::Provider::STRIPE }
    sequence(:provider_subscription_id) { |n| "sub_#{n}" }
    sequence(:provider_subscription_item_id) { |n| "si_#{n}" }
    sequence(:provider_price_id) { |n| "price_subscription_#{n}" }
    provider_customer_id { "cus_test" }
    status { "active" }
    currency { "usd" }
    unit_amount { 1_000 }
    quantity { 1 }
    interval { "month" }
    interval_count { 1 }
    current_period_start { Time.current }
    current_period_end { 30.days.from_now }
    started_at { Time.current }
  end

  factory :payment_purchase, class: "Payment::Purchase" do
    user
    association :product, factory: :payment_product
    provider { PaymentConstants::Provider::STRIPE }
    sequence(:provider_payment_id) { |n| "pi_#{n}" }
    status { "succeeded" }
    unit_amount { 1_000 }
    currency { "usd" }
  end

  factory :access do
    user
    association :product, factory: :payment_product
    status { "active" }
    granted_at { Time.current }
    expires_at { 30.days.from_now }
  end

  factory :payment_webhook_event, class: "Payment::WebhookEvent" do
    provider { PaymentConstants::Provider::STRIPE }
    sequence(:provider_event_id) { |n| "evt_#{n}" }
    event_type { "checkout.session.completed" }
    status { "pending" }
    payload { { "id" => provider_event_id, "type" => event_type, "data" => { "object" => {} } } }
    received_at { Time.current }
  end

  factory :payment_coupon, class: "Payment::Coupon" do
    provider { PaymentConstants::Provider::STRIPE }
    sequence(:provider_coupon_id) { |n| "COUPON#{n}" }
    sequence(:title) { |n| "Coupon #{n}" }
    sequence(:code) { |n| "COUPON#{n}" }
    coupon_type { :percentage }
    amount { 20 }
    currency { "usd" }
    max_usage { 100 }
    max_usage_per_user { 1 }
    used_count { 0 }
    expires_at { 30.days.from_now }
    active { true }
  end

  factory :payment_user_coupon, class: "Payment::UserCoupon" do
    association :coupon, factory: :payment_coupon
    user
    association :product, factory: :payment_product
    payment_id { SecureRandom.uuid }
    payment_type { :purchase }
    discount_amount { 200 }
    original_amount { 1_000 }
    final_amount { 800 }
    currency { "usd" }
  end
end
