# frozen_string_literal: true

# app/models/payment/coupon.rb
class Payment::Coupon < ApplicationRecord
  self.table_name = "coupons"

  # ===== ASSOCIATIONS =====
  belongs_to :referrer, class_name: "User", optional: true
  has_many :user_coupons,
           class_name: "Payment::UserCoupon",
           foreign_key: :coupon_id,
           dependent: :destroy

  # ===== ENUMS =====
  enum :coupon_type, PaymentConstants::CouponType::INTEGER_MAPPING, prefix: true
  enum :currency, {
    usd: PaymentConstants::Currency::USD,
    mmk: PaymentConstants::Currency::MMK,
    sgd: PaymentConstants::Currency::SGD
  }, prefix: true, validate: { allow_nil: true }

  # ===== NORMALIZATIONS =====
  normalizes :currency, with: ->(value) { value.present? ? MoneyService.normalize_currency(value) : nil }

  # ===== VALIDATIONS =====
  validates :title, presence: true
  validates :code,
            presence: true,
            uniqueness: { case_sensitive: false },
            length: { minimum: 6 },
            format: {
              with: /\A[A-Z0-9]+\z/,
              message: "must contain only uppercase letters and numbers (no hyphens or special characters)"
            }
  validates :provider, presence: true, inclusion: { in: PaymentConstants::Provider::ALL }
  validates :amount, numericality: { only_integer: true, greater_than: 0 }
  validates :coupon_type, presence: true
  validates :max_usage, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :max_usage_per_user, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :used_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :validate_percentage_amount
  validate :validate_fixed_currency_presence
  validate :validate_user_usage_within_max_usage
  validate :validate_immutable_fields, on: :update
  validate :validate_failed_status_cannot_be_active, on: :update

  has_metadata Payment::Coupon::Metadata

  # ===== CALLBACKS =====
  before_validation :normalize_code
  before_discard :deactivate
  after_destroy :cleanup_stripe_coupon, if: :stripe_coupon_present?

  # ===== SCOPES =====
  scope :active, -> { where(active: true) }
  scope :unexpired, -> { where("expires_at IS NULL OR expires_at > ?", Time.current) }
  scope :available, -> { active.unexpired.where("max_usage = 0 OR used_count < max_usage") }
  scope :recent, -> { order(created_at: :desc) }

  # ===== INSTANCE METHODS =====
  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  def exhausted?
    max_usage.to_i.positive? && used_count >= max_usage
  end

  def percentage?
    coupon_type_percentage?
  end

  def fixed?
    coupon_type_fixed?
  end

  def sync_processing?
    metadata.processing?
  end

  def sync_succeeded?
    metadata.succeeded?
  end

  def sync_failed?
    metadata.failed?
  end

  def calculate_discount_for(amount_minor:, currency:)
    base_amount = [ amount_minor.to_i, 0 ].max
    discount = if percentage?
      MoneyService.calculate_percentage_discount(base_amount, amount)
    elsif self.currency.blank? || MoneyService.normalize_currency(self.currency) == MoneyService.normalize_currency(currency)
      amount.to_i.clamp(0, base_amount)
    else
      0
    end

    final = [ base_amount - discount, 0 ].max
    { discount_amount: discount, final_amount: final }
  end

  def calculate_discount(product)
    calculate_discount_for(amount_minor: product.unit_amount.to_i, currency: product.currency)
  end

  def applicable_to?(user:, product:)
    validation = validate_applicability(user: user, product: product)
    validation[:valid]
  end

  def validate_applicability(user:, product:)
    return { valid: false, error: MessageService::Payment::COUPON_INVALID } unless active? && kept?
    return { valid: false, error: MessageService::Payment::COUPON_INVALID } if expired?
    return { valid: false, error: MessageService::Payment::COUPON_INVALID } if exhausted?

    if currency.present? && MoneyService.normalize_currency(currency) != MoneyService.normalize_currency(product.currency)
      return { valid: false, error: MessageService::Payment::COUPON_CURRENCY_MISMATCH }
    end

    if target_product_ids.present? && target_product_ids.any? && !target_product_ids.include?(product.id)
      return { valid: false, error: MessageService::Payment::COUPON_NOT_APPLICABLE_PRODUCT }
    end

    if target_user_ids.present? && target_user_ids.any? && !target_user_ids.include?(user.id)
      return { valid: false, error: MessageService::Payment::COUPON_NOT_APPLICABLE_USER }
    end

    if target_role_ids.present? && target_role_ids.any?
      user_role_ids = user.role_ids.map(&:to_s)
      matching_roles = user_role_ids & target_role_ids.map(&:to_s)
      if matching_roles.empty?
        return { valid: false, error: MessageService::Payment::COUPON_NOT_APPLICABLE_ROLE }
      end
    end

    if max_usage_per_user.to_i.positive?
      user_usage_count = user_coupons.where(user_id: user.id).count
      if user_usage_count >= max_usage_per_user
        return { valid: false, error: MessageService::Payment::COUPON_INVALID }
      end
    end

    if referrer_id.present? && user.id == referrer_id
      return { valid: false, error: MessageService::Payment::COUPON_INVALID }
    end

    discount_data = calculate_discount(product)
    {
      valid: true,
      coupon: self,
      original_amount: product.unit_amount.to_i,
      discount_amount: discount_data[:discount_amount],
      final_amount: discount_data[:final_amount],
      currency: product.currency
    }
  end

  private

  def normalize_code
    self.code = code.to_s.strip.upcase if code.present?
  end

  def validate_percentage_amount
    return unless percentage?

    if amount.present? && (amount <= 0 || amount > 100)
      errors.add(:amount, "Percentage discount must be between 1 and 100")
    end
  end

  def validate_fixed_currency_presence
    return unless fixed?

    if currency.blank?
      errors.add(:currency, "Currency must be specified for fixed amount coupons")
    end
  end

  def validate_user_usage_within_max_usage
    return unless max_usage_per_user.to_i.positive? && max_usage.to_i.positive?

    if max_usage_per_user > max_usage
      errors.add(:max_usage_per_user, "cannot exceed maximum total usage limit")
    end
  end

  def validate_immutable_fields
    immutable_attrs = %w[code coupon_type amount currency max_usage expires_at]
    changed_immutables = immutable_attrs.select { |attr| attribute_changed?(attr) }
    if changed_immutables.any?
      errors.add(:base, "Coupon terms (#{changed_immutables.join(', ')}) are immutable once created. Delete and recreate coupon instead.")
    end
  end

  def validate_failed_status_cannot_be_active
    return unless active?

    if sync_failed?
      errors.add(:active, "cannot be set to true for coupons that failed Stripe synchronization. Inspect the sync failure and delete the coupon.")
    end
  end

  def deactivate
    self.active = false
  end

  def cleanup_stripe_coupon
    provider_id = provider_coupon_id.presence || (sync_succeeded? ? code : nil)
    return if provider_id.blank?

    begin
      Stripe::Coupon.delete(provider_id)
      Rails.logger.info("[Coupon] Deleted Stripe coupon: #{provider_id}")
    rescue Stripe::InvalidRequestError => e
      Rails.logger.info("[Coupon] Stripe coupon #{provider_id} not found or already deleted: #{e.message}")
    rescue => e
      Rails.logger.warn("[Coupon] Could not delete Stripe coupon #{provider_id}: #{e.message}")
    end
  end

  def stripe_coupon_present?
    provider == PaymentConstants::Provider::STRIPE && (provider_coupon_id.present? || sync_succeeded?)
  end
end
