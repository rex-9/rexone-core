# app/serializers/payment/subscription_serializer.rb
class Payment::SubscriptionSerializer < ApplicationSerializer
  attributes :id,
            :provider,
            :provider_subscription_id,
            :provider_customer_id,
            :provider_subscription_item_id,
            :provider_price_id,
            :status,
            :currency,
            :unit_amount,
            :quantity,
            :interval,
            :interval_count,
            :payment_method_id,
            :payment_method_type,
            :current_period_start,
            :current_period_end,
            :started_at,
            :ended_at,
            :canceled_at,
            :cancel_at,
            :cancel_at_period_end,
            :created_at,
            :updated_at,
            :user_id,
            :product_id

  belongs_to :user, serializer: UserSerializer
  belongs_to :product, serializer: Payment::ProductSerializer

  attribute :provider_label do |subscription|
    PaymentConstants::Provider.label(subscription.provider)
  end

  # Status helpers
  attribute :active do |subscription|
    subscription.active?
  end

  attribute :canceled do |subscription|
    subscription.canceled?
  end

  attribute :past_due do |subscription|
    subscription.past_due?
  end

  attribute :ended do |subscription|
    subscription.ended?
  end

  attribute :expired do |subscription|
    subscription.expired?
  end

  attribute :scheduled_for_cancellation do |subscription|
    subscription.scheduled_for_cancellation?
  end

  attribute :cancelable do |subscription|
    subscription.cancelable?
  end

  # Days until renewal
  attribute :renewing do |subscription|
    subscription.renewing?
  end

  attribute :days_until_renewal do |subscription|
    subscription.days_until_renewal
  end

  attribute :days_until_period_end do |subscription|
    subscription.days_until_period_end
  end
  # Payment method display
  attribute :payment_method_display do |subscription|
    subscription.payment_method_display
  end

  attribute :card_last4 do |subscription|
    subscription.card_last4
  end

  attribute :card_brand do |subscription|
    subscription.card_brand
  end

  attribute :card_funding do |subscription|
    subscription.card_funding
  end

  attribute :masked_card_number do |subscription|
    subscription.masked_card_number
  end

  # Product details
  attribute :product_name do |subscription|
    subscription.product&.name
  end

  attribute :product_code do |subscription|
    subscription.product&.code
  end

  attribute :user_name do |subscription|
    subscription.user&.name
  end

  attribute :username do |subscription|
    subscription.user&.username
  end

  attribute :user_email do |subscription|
    subscription.user&.email
  end

  attribute :price do |subscription|
    subscription.unit_amount.present? && subscription.currency.present? ? subscription.display_price : subscription.product&.display_price
  end

  attribute :period_label do |subscription|
    subscription.product&.period_label
  end

  attribute :coupon do |subscription|
    Payment::UserCouponSerializer.record_attributes(subscription.user_coupon)
  end
end
