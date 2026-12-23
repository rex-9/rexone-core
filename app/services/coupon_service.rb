# frozen_string_literal: true

# app/services/coupon_service.rb
class CouponService
  LOG_PREFIX = "[CouponService]"

  class << self
    def validate(user:, product:, code:)
      normalized_code = code.to_s.strip.upcase
      coupon = Payment::Coupon.find_by(code: normalized_code)

      unless coupon
        return {
          valid: false,
          error: MessageService::Payment::COUPON_INVALID,
          code: normalized_code
        }
      end

      result = coupon.validate_applicability(user: user, product: product)
      if !result[:valid] && [
        MessageService::Payment::COUPON_NOT_FOUND,
        MessageService::Payment::COUPON_EXPIRED,
        MessageService::Payment::COUPON_USAGE_LIMIT_REACHED,
        MessageService::Payment::COUPON_USER_LIMIT_REACHED,
        MessageService::Payment::COUPON_NOT_APPLICABLE_ROLE
      ].include?(result[:error])
        result[:error] = MessageService::Payment::COUPON_INVALID
      end

      result
    end

    def allowed?(user_id)
      cooldown_remaining(user_id) <= 0
    end

    def cooldown_remaining(user_id)
      cooldown_until = CacheService.read(cooldown_key(user_id)).to_i
      remaining = cooldown_until - Time.now.to_i
      remaining.positive? ? remaining : 0
    end

    def record_failure(user_id)
      attempts = CacheService.increment(attempts_key(user_id), 1, expires_in: 1.hour) || 1

      cooldown = case attempts
      when 1, 2   then 0
      when 3      then 30
      when 4, 5   then 0
      when 6      then 60
      when 7, 8   then 0
      when 9      then 120
      when 10, 11 then 0
      else             300
      end

      if cooldown.positive?
        cooldown_until = Time.now.to_i + cooldown
        CacheService.write(cooldown_key(user_id), cooldown_until, expires_in: cooldown + 5)
      end

      {
        remaining_attempts: cooldown.positive? ? 0 : 3 - (attempts % 3),
        cooldown_remaining: cooldown,
        locked: cooldown.positive?
      }
    end

    def record_success(user_id)
      CacheService.delete(attempts_key(user_id))
      CacheService.delete(cooldown_key(user_id))
    rescue => e
      Rails.logger.error("#{LOG_PREFIX} Failed to record success: #{e.message}")
    end

    def attempts_key(user_id)
      "coupon:attempts:#{user_id}"
    end

    def cooldown_key(user_id)
      "coupon:cooldown:#{user_id}"
    end

    def apply_to_checkout!(user:, product:, coupon:, payment_id:, payment_type:, original_amount: product.unit_amount.to_i, currency: product.currency)
      ActiveRecord::Base.transaction do
        # Acquire lock on user to serialize concurrent checkout requests for the same user
        user.lock!

        existing = Payment::UserCoupon.find_by(
          coupon_id: coupon.id,
          payment_id: payment_id,
          payment_type: payment_type
        )
        return existing if existing

        # Enforce per-user usage limit under transactional lock
        if coupon.max_usage_per_user.to_i.positive?
          user_redemption_count = Payment::UserCoupon.where(user_id: user.id, coupon_id: coupon.id).count
          if user_redemption_count >= coupon.max_usage_per_user
            raise Payment::Providers::Error, MessageService::Payment.t(MessageService::Payment::COUPON_USER_LIMIT_REACHED)
          end
        end

        # Atomic increment with race condition protection
        updated_rows = Payment::Coupon.where(id: coupon.id)
                                      .where("max_usage = 0 OR max_usage IS NULL OR used_count < max_usage")
                                      .update_all("used_count = used_count + 1")

        if updated_rows.zero?
          raise Payment::Providers::Error, MessageService::Payment.t(MessageService::Payment::COUPON_USAGE_LIMIT_REACHED)
        end

        resolved_amount = original_amount.to_i
        resolved_currency = MoneyService.normalize_currency(currency)
        discount_info = coupon.calculate_discount_for(amount_minor: resolved_amount, currency: resolved_currency)

        Payment::UserCoupon.create!(
          coupon: coupon,
          user: user,
          product: product,
          payment_id: payment_id,
          payment_type: payment_type,
          discount_amount: discount_info[:discount_amount],
          original_amount: resolved_amount,
          final_amount: discount_info[:final_amount],
          currency: resolved_currency
        )
      end
    end

    def ensure_stripe_coupon(coupon, raise_on_error: false)
      return coupon.provider_coupon_id if coupon.provider_coupon_id.present?

      stripe_params = {
        id: coupon.code,
        name: coupon.title,
        duration: "once"
      }

      if coupon.percentage?
        stripe_params[:percent_off] = coupon.amount
      else
        stripe_params[:amount_off] = coupon.amount
        stripe_params[:currency] = coupon.currency || PaymentConstants::Currency::USD
      end

      stripe_params[:max_redemptions] = coupon.max_usage if coupon.max_usage.to_i.positive?
      stripe_params[:redeem_by] = coupon.expires_at.to_i if coupon.expires_at.present?

      begin
        stripe_coupon = Stripe::Coupon.create(stripe_params)
        coupon.update_column(:provider_coupon_id, stripe_coupon.id)
        stripe_coupon.id
      rescue Stripe::InvalidRequestError => e
        if e.message.include?("already exists")
          coupon.update_column(:provider_coupon_id, coupon.code)
          coupon.code
        else
          Rails.logger.error("#{LOG_PREFIX} Failed to create Stripe coupon: #{e.message}")
          raise if raise_on_error
          nil
        end
      rescue Stripe::RateLimitError, Stripe::APIConnectionError, Stripe::APIError, Timeout::Error => e
        Rails.logger.error("#{LOG_PREFIX} Stripe API error syncing coupon #{coupon.code}: #{e.message}")
        raise if raise_on_error
        nil
      rescue => e
        Rails.logger.error("#{LOG_PREFIX} Error syncing Stripe coupon #{coupon.code}: #{e.message}")
        raise if raise_on_error
        nil
      end
    end

    def create_batch!(base_attributes:, count:, prefix:)
      configured_limit = SettingService.get(SettingConstants::Keys::PAYMENT_BATCH_COUPON_LIMIT).to_i
      max_batch_limit = configured_limit.positive? ? configured_limit : PaymentConstants::Batch::MAX_COUPONS

      resolved_count = count.to_i
      resolved_count = 10 if resolved_count <= 0
      resolved_count = [ resolved_count, max_batch_limit ].min
      sanitized_prefix = prefix.to_s.strip.upcase.gsub(/[^A-Z0-9]/, "")

      attributes = base_attributes.dup
      attributes[:active] = false
      attributes[:metadata] = (attributes[:metadata] || {}).merge(
        "status" => PaymentConstants::SyncStatus::PROCESSING
      )

      created_coupons = []
      ActiveRecord::Base.transaction do
        resolved_count.times do
          code = loop do
            random_part = SecureRandom.alphanumeric(8).upcase.gsub(/[^A-Z0-9]/, "")
            candidate = "#{sanitized_prefix}#{random_part}"
            break candidate unless ::Payment::Coupon.exists?(code: candidate)
          end

          created_coupons << ::Payment::Coupon.create!(attributes.merge(code: code))
        end
      end

      created_coupons.map(&:id).each_slice(50) do |coupon_ids_slice|
        Payment::SyncBatchCouponsJob.perform_later(coupon_ids_slice)
      end

      created_coupons
    end
  end
end
