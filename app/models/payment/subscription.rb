# app/models/payment/subscription.rb
# Synced with Stripe Subscription Object
# https://docs.stripe.com/api/subscriptions/object
class Payment::Subscription < ApplicationRecord
  self.table_name = "payment_subscriptions"

  # ===== ASSOCIATIONS =====
  belongs_to :user
  belongs_to :product, -> { with_discarded }, class_name: "Payment::Product", inverse_of: :subscriptions
  has_one :user_coupon, -> { where(payment_type: :subscription) },
          class_name: "Payment::UserCoupon",
          foreign_key: :payment_id,
          dependent: :nullify,
          inverse_of: false
  has_one :coupon, through: :user_coupon, class_name: "Payment::Coupon"

  has_metadata Payment::Subscription::Metadata
  has_metadata Payment::PaymentMethodDetails, attribute_name: :payment_method_details

  # ===== ENUMS =====
  enum :status, {
    incomplete: PaymentConstants::SubscriptionStatus::INCOMPLETE,
    active: PaymentConstants::SubscriptionStatus::ACTIVE,
    past_due: PaymentConstants::SubscriptionStatus::PAST_DUE,
    canceled: PaymentConstants::SubscriptionStatus::CANCELED,
    incomplete_expired: PaymentConstants::SubscriptionStatus::INCOMPLETE_EXPIRED,
    unpaid: PaymentConstants::SubscriptionStatus::UNPAID,
    trialing: PaymentConstants::SubscriptionStatus::TRIALING,
    paused: PaymentConstants::SubscriptionStatus::PAUSED
  }

  # ===== NORMALIZATIONS =====
  normalizes :currency, with: ->(value) { MoneyService.normalize_currency(value) }

  # ===== VALIDATIONS =====
  validates :provider, presence: true, inclusion: { in: PaymentConstants::Provider::ALL }
  validates :provider_subscription_id, presence: true, uniqueness: true
  validates :currency, :interval, :current_period_start, :current_period_end,
            :started_at, presence: true
  validates :provider_subscription_item_id, :provider_price_id, presence: true, if: :stripe?
  validates :status, presence: true
  validates :unit_amount, numericality: { greater_than_or_equal_to: 0, only_integer: true }
  validates :quantity, :interval_count, numericality: { greater_than: 0, only_integer: true }
  validates :currency, format: { with: /\A[a-z]{3}\z/ }
  validates :interval, inclusion: { in: PaymentConstants::BillingInterval::ALL }
  validate :current_period_end_not_before_start

  after_destroy :cleanup_provider_subscription, if: -> { stripe? && provider_subscription_id.present? }

  # ===== SCOPES =====
  scope :active, -> { where(status: PaymentConstants::SubscriptionStatus::ACTIVE) }
  scope :active_or_trialing, -> {
    where(status: [ PaymentConstants::SubscriptionStatus::ACTIVE, PaymentConstants::SubscriptionStatus::TRIALING ])
  }
  scope :canceled, -> { where(status: PaymentConstants::SubscriptionStatus::CANCELED) }
  scope :past_due, -> { where(status: PaymentConstants::SubscriptionStatus::PAST_DUE) }
  scope :trialing, -> { where(status: PaymentConstants::SubscriptionStatus::TRIALING) }
  scope :paused, -> { where(status: PaymentConstants::SubscriptionStatus::PAUSED) }
  scope :expiring_soon, -> { active.where("current_period_end < ?", 7.days.from_now) }
  scope :for_provider, ->(provider_name) { where(provider: provider_name) }

  # ===== INSTANCE METHODS =====

  # Status helpers
  def stripe?
    provider == PaymentConstants::Provider::STRIPE
  end

  def google_play?
    provider == PaymentConstants::Provider::GOOGLE_PLAY
  end

  def app_store?
    provider == PaymentConstants::Provider::APP_STORE
  end

  def in_app?
    google_play? || app_store?
  end

  def active?
    status == PaymentConstants::SubscriptionStatus::ACTIVE
  end

  def canceled?
    status == PaymentConstants::SubscriptionStatus::CANCELED
  end

  def past_due?
    status == PaymentConstants::SubscriptionStatus::PAST_DUE
  end

  def trialing?
    status == PaymentConstants::SubscriptionStatus::TRIALING
  end

  def paused?
    status == PaymentConstants::SubscriptionStatus::PAUSED
  end

  def incomplete?
    status == PaymentConstants::SubscriptionStatus::INCOMPLETE
  end

  def ended?
    status == PaymentConstants::SubscriptionStatus::CANCELED || ended_at.present?
  end

  def expired?
    status == PaymentConstants::SubscriptionStatus::INCOMPLETE_EXPIRED ||
      status == PaymentConstants::SubscriptionStatus::CANCELED ||
      (ended_at.present? && ended_at <= Time.current)
  end

  def scheduled_for_cancellation?
    cancel_at_period_end? && !ended?
  end

  def renewing?
    active? && !scheduled_for_cancellation?
  end

  def cancelable?
    stripe? &&
      [ PaymentConstants::SubscriptionStatus::ACTIVE, PaymentConstants::SubscriptionStatus::TRIALING ].include?(status) &&
      !scheduled_for_cancellation? &&
      !ended?
  end

  def display_price
    MoneyService.format(unit_amount, currency)
  end

  # Billing helpers
  def days_until_period_end
    return nil unless current_period_end.present?
    return 0 if current_period_end <= Time.current

    ((current_period_end - Time.current) / 1.day).ceil
  end

  def days_until_renewal
    return nil unless renewing?

    days_until_period_end
  end

  # Payment method display
  def card_last4
    payment_method_details.last4
  end

  def card_brand
    payment_method_details.brand.presence || payment_method_type.presence || "card"
  end

  def card_funding
    payment_method_details.funding
  end

  def masked_card_number
    "**** **** **** #{card_last4}" if card_last4.present?
  end

  def payment_method_display
    if payment_method_id.blank?
      return PaymentConstants::Provider.label(provider) || "Unknown" unless stripe?

      return "Unknown"
    end

    brand = card_brand&.capitalize || payment_method_type&.capitalize || "Other"
    card_last4.present? ? "#{brand} ending in #{card_last4}" : brand
  end

  def cleanup_provider_subscription
    return unless stripe? && provider_subscription_id.present?

    begin
      Stripe::Subscription.cancel(provider_subscription_id)
      Rails.logger.info("[Subscription] Canceled Stripe subscription: #{provider_subscription_id}")
    rescue Stripe::InvalidRequestError => e
      Rails.logger.info("[Subscription] Stripe subscription #{provider_subscription_id} not found or already canceled: #{e.message}")
    rescue => e
      Rails.logger.warn("[Subscription] Could not cancel Stripe subscription #{provider_subscription_id}: #{e.message}")
    end
  end

  private

  def current_period_end_not_before_start
    return if current_period_start.blank? || current_period_end.blank?

    if current_period_end < current_period_start
      errors.add(:current_period_end, "must be on or after current_period_start")
    end
  end
end
