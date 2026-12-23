# frozen_string_literal: true

# app/constants/payment_constants.rb
module PaymentConstants
  module Provider
    STRIPE        = "stripe".freeze
    GOOGLE_PLAY   = "google_play".freeze
    APP_STORE     = "app_store".freeze
    IN_APP_FILTER = "in_app".freeze
    IN_APP        = [ GOOGLE_PLAY, APP_STORE ].freeze
    ALL           = [ STRIPE, GOOGLE_PLAY, APP_STORE ].freeze

    LABELS = {
      STRIPE      => "Stripe",
      GOOGLE_PLAY => "Google Play",
      APP_STORE   => "Apple App Store"
    }.freeze

    def self.label(provider)
      key = provider.to_s.strip.downcase
      return nil if key.empty?

      LABELS[key] || key.tr("_-", " ").split.map(&:capitalize).join(" ")
    end
  end

  module StripeApi
    VERSION = "2026-08-26.dahlia".freeze
  end

  module SubscriptionStatus
    INCOMPLETE         = "incomplete".freeze
    ACTIVE             = "active".freeze
    PAST_DUE           = "past_due".freeze
    CANCELED           = "canceled".freeze
    INCOMPLETE_EXPIRED = "incomplete_expired".freeze
    UNPAID             = "unpaid".freeze
    TRIALING           = "trialing".freeze
    PAUSED             = "paused".freeze
    ALL                = [
      INCOMPLETE, ACTIVE, PAST_DUE, CANCELED,
      INCOMPLETE_EXPIRED, UNPAID, TRIALING, PAUSED
    ].freeze
  end

  module BillingInterval
    DAY   = "day".freeze
    WEEK  = "week".freeze
    MONTH = "month".freeze
    YEAR  = "year".freeze
    ALL   = [ DAY, WEEK, MONTH, YEAR ].freeze
  end

  module PurchaseStatus
    SUCCEEDED               = "succeeded".freeze
    PROCESSING              = "processing".freeze
    REQUIRES_ACTION         = "requires_action".freeze
    REQUIRES_CAPTURE        = "requires_capture".freeze
    REQUIRES_CONFIRMATION   = "requires_confirmation".freeze
    REQUIRES_PAYMENT_METHOD = "requires_payment_method".freeze
    CANCELED                = "canceled".freeze
    ALL                     = [
      SUCCEEDED, PROCESSING, REQUIRES_ACTION, REQUIRES_CAPTURE,
      REQUIRES_CONFIRMATION, REQUIRES_PAYMENT_METHOD, CANCELED
    ].freeze
  end

  module WebhookStatus
    PENDING    = "pending".freeze
    PROCESSING = "processing".freeze
    PROCESSED  = "processed".freeze
    FAILED     = "failed".freeze
    ALL        = [ PENDING, PROCESSING, PROCESSED, FAILED ].freeze
  end

  module StripeEvent
    CHECKOUT_SESSION_COMPLETED               = "checkout.session.completed".freeze
    CHECKOUT_SESSION_ASYNC_PAYMENT_SUCCEEDED = "checkout.session.async_payment_succeeded".freeze
    CHECKOUT_SESSION_ASYNC_PAYMENT_FAILED    = "checkout.session.async_payment_failed".freeze
    CHECKOUT_SESSION_EXPIRED                 = "checkout.session.expired".freeze
    CHARGE_REFUNDED                          = "charge.refunded".freeze
    CHARGE_DISPUTE_CREATED                   = "charge.dispute.created".freeze
    INVOICE_PAYMENT_FAILED                   = "invoice.payment_failed".freeze
    PAYMENT_INTENT_PAYMENT_FAILED            = "payment_intent.payment_failed".freeze
    SETUP_INTENT_SETUP_FAILED                = "setup_intent.setup_failed".freeze
    SUBSCRIPTION_CREATED                     = "customer.subscription.created".freeze
    SUBSCRIPTION_UPDATED                     = "customer.subscription.updated".freeze
    SUBSCRIPTION_DELETED                     = "customer.subscription.deleted".freeze
    SUBSCRIPTION_PAUSED                      = "customer.subscription.paused".freeze
    SUBSCRIPTION_RESUMED                     = "customer.subscription.resumed".freeze
    PRODUCT_UPDATED                          = "product.updated".freeze
    PRICE_CREATED                            = "price.created".freeze
    PRICE_UPDATED                            = "price.updated".freeze
    PRICE_DELETED                            = "price.deleted".freeze

    COUPON_CREATED                           = "coupon.created".freeze
    COUPON_UPDATED                           = "coupon.updated".freeze
    COUPON_DELETED                           = "coupon.deleted".freeze

    ALL = [
      CHECKOUT_SESSION_COMPLETED,
      CHECKOUT_SESSION_ASYNC_PAYMENT_SUCCEEDED,
      CHECKOUT_SESSION_ASYNC_PAYMENT_FAILED,
      CHECKOUT_SESSION_EXPIRED,
      CHARGE_REFUNDED,
      CHARGE_DISPUTE_CREATED,
      INVOICE_PAYMENT_FAILED,
      PAYMENT_INTENT_PAYMENT_FAILED,
      SETUP_INTENT_SETUP_FAILED,
      SUBSCRIPTION_CREATED,
      SUBSCRIPTION_UPDATED, SUBSCRIPTION_DELETED,
      SUBSCRIPTION_PAUSED, SUBSCRIPTION_RESUMED,
      PRODUCT_UPDATED,
      PRICE_CREATED, PRICE_UPDATED, PRICE_DELETED,
      COUPON_CREATED, COUPON_UPDATED, COUPON_DELETED
    ].freeze
  end

  module AppStoreNotificationType
    SUBSCRIBED                = "SUBSCRIBED".freeze
    DID_CHANGE_RENEWAL_PREF   = "DID_CHANGE_RENEWAL_PREF".freeze
    DID_CHANGE_RENEWAL_STATUS = "DID_CHANGE_RENEWAL_STATUS".freeze
    OFFER_REDEEMED            = "OFFER_REDEEMED".freeze
    DID_RENEW                 = "DID_RENEW".freeze
    EXPIRED                   = "EXPIRED".freeze
    DID_FAIL_TO_RENEW         = "DID_FAIL_TO_RENEW".freeze
    GRACE_PERIOD_EXPIRED      = "GRACE_PERIOD_EXPIRED".freeze
    PRICE_INCREASE            = "PRICE_INCREASE".freeze
    REFUND                    = "REFUND".freeze
    REFUND_DECLINED           = "REFUND_DECLINED".freeze
    CONSUMPTION_REQUEST       = "CONSUMPTION_REQUEST".freeze
    RENEWAL_EXTENDED          = "RENEWAL_EXTENDED".freeze
    REVOKE                    = "REVOKE".freeze
    TEST                      = "TEST".freeze

    ALL = [
      SUBSCRIBED,
      DID_CHANGE_RENEWAL_PREF,
      DID_CHANGE_RENEWAL_STATUS,
      OFFER_REDEEMED,
      DID_RENEW,
      EXPIRED,
      DID_FAIL_TO_RENEW,
      GRACE_PERIOD_EXPIRED,
      PRICE_INCREASE,
      REFUND,
      REFUND_DECLINED,
      CONSUMPTION_REQUEST,
      RENEWAL_EXTENDED,
      REVOKE,
      TEST
    ].freeze
  end
  AppStoreEvent = AppStoreNotificationType

  module AppStoreSubtype
    INITIAL_BUY         = "INITIAL_BUY".freeze
    RESUBSCRIBE         = "RESUBSCRIBE".freeze
    AUTO_RENEW_ENABLED  = "AUTO_RENEW_ENABLED".freeze
    AUTO_RENEW_DISABLED = "AUTO_RENEW_DISABLED".freeze
    VOLUNTARY           = "VOLUNTARY".freeze
    BILLING_RETRY       = "BILLING_RETRY".freeze
    GRACE_PERIOD        = "GRACE_PERIOD".freeze
    BILLING_RECOVERY    = "BILLING_RECOVERY".freeze
  end

  module GooglePlayNotificationType
    SUBSCRIPTION_RECOVERED              = "SUBSCRIPTION_RECOVERED".freeze
    SUBSCRIPTION_RENEWED                = "SUBSCRIPTION_RENEWED".freeze
    SUBSCRIPTION_CANCELED               = "SUBSCRIPTION_CANCELED".freeze
    SUBSCRIPTION_PURCHASED              = "SUBSCRIPTION_PURCHASED".freeze
    SUBSCRIPTION_ON_HOLD                = "SUBSCRIPTION_ON_HOLD".freeze
    SUBSCRIPTION_IN_GRACE_PERIOD        = "SUBSCRIPTION_IN_GRACE_PERIOD".freeze
    SUBSCRIPTION_RESTARTED              = "SUBSCRIPTION_RESTARTED".freeze
    SUBSCRIPTION_PRICE_CHANGE_CONFIRMED = "SUBSCRIPTION_PRICE_CHANGE_CONFIRMED".freeze
    SUBSCRIPTION_DEFERRED               = "SUBSCRIPTION_DEFERRED".freeze
    SUBSCRIPTION_PAUSED                 = "SUBSCRIPTION_PAUSED".freeze
    SUBSCRIPTION_REVOKED                = "SUBSCRIPTION_REVOKED".freeze
    SUBSCRIPTION_EXPIRED                = "SUBSCRIPTION_EXPIRED".freeze
    ONE_TIME_PRODUCT_PURCHASED          = "ONE_TIME_PRODUCT_PURCHASED".freeze
    ONE_TIME_PRODUCT_CANCELED           = "ONE_TIME_PRODUCT_CANCELED".freeze
    TEST                                = "TEST".freeze

    ALL = [
      SUBSCRIPTION_RECOVERED,
      SUBSCRIPTION_RENEWED,
      SUBSCRIPTION_CANCELED,
      SUBSCRIPTION_PURCHASED,
      SUBSCRIPTION_ON_HOLD,
      SUBSCRIPTION_IN_GRACE_PERIOD,
      SUBSCRIPTION_RESTARTED,
      SUBSCRIPTION_PRICE_CHANGE_CONFIRMED,
      SUBSCRIPTION_DEFERRED,
      SUBSCRIPTION_PAUSED,
      SUBSCRIPTION_REVOKED,
      SUBSCRIPTION_EXPIRED,
      ONE_TIME_PRODUCT_PURCHASED,
      ONE_TIME_PRODUCT_CANCELED,
      TEST
    ].freeze

    SUBSCRIPTION_NUMERIC_MAP = {
      1  => SUBSCRIPTION_RECOVERED,
      2  => SUBSCRIPTION_RENEWED,
      3  => SUBSCRIPTION_CANCELED,
      4  => SUBSCRIPTION_PURCHASED,
      5  => SUBSCRIPTION_ON_HOLD,
      6  => SUBSCRIPTION_IN_GRACE_PERIOD,
      7  => SUBSCRIPTION_RESTARTED,
      8  => SUBSCRIPTION_PRICE_CHANGE_CONFIRMED,
      9  => SUBSCRIPTION_DEFERRED,
      10 => SUBSCRIPTION_PAUSED,
      12 => SUBSCRIPTION_REVOKED,
      13 => SUBSCRIPTION_EXPIRED
    }.freeze

    ONE_TIME_NUMERIC_MAP = {
      1 => ONE_TIME_PRODUCT_PURCHASED,
      2 => ONE_TIME_PRODUCT_CANCELED
    }.freeze
  end
  GooglePlayEvent = GooglePlayNotificationType

  module GooglePlaySubscriptionState
    ACTIVE          = "SUBSCRIPTION_STATE_ACTIVE".freeze
    IN_GRACE_PERIOD = "SUBSCRIPTION_STATE_IN_GRACE_PERIOD".freeze
    CANCELED        = "SUBSCRIPTION_STATE_CANCELED".freeze
    ON_HOLD         = "SUBSCRIPTION_STATE_ON_HOLD".freeze
    PAUSED          = "SUBSCRIPTION_STATE_PAUSED".freeze
    EXPIRED         = "SUBSCRIPTION_STATE_EXPIRED".freeze
    PENDING         = "SUBSCRIPTION_STATE_PENDING".freeze
  end

  module StripeMode
    SUBSCRIPTION = "subscription".freeze
    PAYMENT      = "payment".freeze
  end

  module StripeStatus
    PAID       = "paid".freeze
    PAST_DUE   = "past_due".freeze
    CANCELED   = "canceled".freeze
    REFUNDED   = "refunded".freeze
    OTHER      = "other".freeze
  end

  module CouponType
    PERCENTAGE = "percentage".freeze
    FIXED      = "fixed".freeze
    ALL        = [ PERCENTAGE, FIXED ].freeze
    INTEGER_MAPPING = {
      percentage: 0,
      fixed: 1
    }.freeze
  end

  module PaymentType
    PURCHASE     = "purchase".freeze
    SUBSCRIPTION = "subscription".freeze
    ALL          = [ PURCHASE, SUBSCRIPTION ].freeze
    INTEGER_MAPPING = {
      purchase: 0,
      subscription: 1
    }.freeze
  end

  module Currency
    USD = "usd".freeze
    MMK = "mmk".freeze
    SGD = "sgd".freeze
    ALL = [ USD, MMK, SGD ].freeze
  end

  module SyncStatus
    PENDING    = "pending".freeze
    PROCESSING = "processing".freeze
    SUCCEEDED  = "succeeded".freeze
    FAILED     = "failed".freeze
    ALL        = [ PENDING, PROCESSING, SUCCEEDED, FAILED ].freeze
  end

  module Batch
    MAX_COUPONS = 100
  end
end
