# frozen_string_literal: true

# app/constants/seed_constants.rb
module SeedConstants
  module RoleDescriptions
    SUPER_ADMIN = "Full system access".freeze
    ADMIN       = "Admin with limited role management".freeze
    TEST_ADMIN  = "QA and payment tester with access to internal test coupons".freeze
    USER        = "Default user role for all registered users".freeze
  end

  module DefaultCoupons
    INTERNAL_TEST_100 = {
      code: "TEST100".freeze,
      title: "Internal QA 100% Off".freeze,
      description: "Internal 100% discount coupon restricted to test_admin and super_admin roles for live payment testing.".freeze,
      coupon_type: PaymentConstants::CouponType::PERCENTAGE,
      amount: 100,
      provider: PaymentConstants::Provider::STRIPE,
      active: true,
      max_usage: 0,
      max_usage_per_user: 0
    }.freeze
  end
end
