# frozen_string_literal: true

class HardenPaymentFinancialConstraints < ActiveRecord::Migration[8.1]
  def change
    add_index :user_coupons,
              [ :coupon_id, :payment_id, :payment_type ],
              unique: true,
              name: "index_user_coupons_on_coupon_and_payment"

    add_check_constraint :payment_products,
                         "unit_amount >= 0",
                         name: "chk_payment_products_non_negative_unit_amount"

    add_check_constraint :payment_purchases,
                         "unit_amount >= 0 AND COALESCE(amount_received, 0) >= 0 AND COALESCE(amount_capturable, 0) >= 0",
                         name: "chk_payment_purchases_non_negative_amounts"

    add_check_constraint :payment_subscriptions,
                         "unit_amount >= 0 AND quantity > 0 AND interval_count > 0",
                         name: "chk_payment_subscriptions_positive_billing_fields"

    add_check_constraint :coupons,
                         "amount > 0 AND used_count >= 0 AND COALESCE(max_usage, 0) >= 0 AND COALESCE(max_usage_per_user, 0) >= 0",
                         name: "chk_coupons_valid_amounts_and_limits"

    add_check_constraint :user_coupons,
                         "discount_amount >= 0 AND original_amount >= 0 AND final_amount >= 0 AND discount_amount <= original_amount AND final_amount = original_amount - discount_amount",
                         name: "chk_user_coupons_valid_discount_arithmetic"
  end
end
