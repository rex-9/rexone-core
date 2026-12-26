# frozen_string_literal: true

# app/models/payment/user_coupon.rb
class Payment::UserCoupon < ApplicationRecord
  self.table_name = "user_coupons"

  # ===== ASSOCIATIONS =====
  belongs_to :coupon, class_name: "Payment::Coupon", inverse_of: :user_coupons
  belongs_to :user, inverse_of: :user_coupons
  belongs_to :product, -> { with_discarded }, class_name: "Payment::Product", inverse_of: :user_coupons

  # ===== ENUMS =====
  enum :payment_type, PaymentConstants::PaymentType::INTEGER_MAPPING, prefix: true

  # ===== NORMALIZATIONS =====
  normalizes :currency, with: ->(value) { MoneyService.normalize_currency(value) }

  # ===== VALIDATIONS =====
  validates :payment_id, presence: true
  validates :payment_type, presence: true
  validates :coupon_id, uniqueness: { scope: %i[payment_id payment_type] }
  validates :discount_amount, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :original_amount, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :final_amount, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :currency, presence: true, format: { with: /\A[a-z]{3}\z/ }
  validate :validate_discount_arithmetic

  # ===== SCOPES =====
  scope :recent, -> { order(created_at: :desc) }
  scope :for_user, ->(user_id) { where(user_id: user_id) }
  scope :for_coupon, ->(coupon_id) { where(coupon_id: coupon_id) }

  # ===== INSTANCE METHODS =====
  def purchase?
    payment_type_purchase?
  end

  def subscription?
    payment_type_subscription?
  end

  def payment
    if purchase?
      Payment::Purchase.find_by(id: payment_id)
    else
      Payment::Subscription.find_by(id: payment_id)
    end
  end

  private

  def validate_discount_arithmetic
    return if discount_amount.nil? || original_amount.nil? || final_amount.nil?

    if discount_amount > original_amount
      errors.add(:discount_amount, "cannot exceed original amount")
    end

    if final_amount != original_amount - discount_amount
      errors.add(:final_amount, "must equal original amount minus discount amount")
    end
  end
end
