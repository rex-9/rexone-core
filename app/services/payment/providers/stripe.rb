# frozen_string_literal: true

# app/services/payment/providers/stripe.rb
require "stripe"

module Payment
  module Providers
    class Stripe < Base
      Stripe = ::Stripe
      STRIPE_LOG_PREFIX = "[Stripe]".freeze
      MOBILE_RETURN_PATH = "/payment/mobile-return".freeze
      SUPPORTED_WEBHOOK_EVENT_TYPES = PaymentConstants::StripeEvent::ALL

      def initialize
        Stripe.api_key = AppConfig::STRIPE_SECRET_KEY
        Stripe.api_version = PaymentConstants::StripeApi::VERSION
        Stripe.max_network_retries = 2
        Stripe.log_level = "info" if Rails.env.development?
        @webhook_secret = AppConfig::STRIPE_WEBHOOK_SECRET
      end

      # ===== CUSTOMER =====
      def create_customer(user_id: nil, user: nil)
        with_stripe_error("Create Customer") do
          user ||= User.find(user_id)
          return { customer_id: user.stripe_customer_id } if user.stripe_customer_id.present?

          customer = Stripe::Customer.create(
            email: user.email,
            metadata: { user_id: user.id }
          )
          user.update!(stripe_customer_id: customer.id)
          { customer_id: customer.id }
        end
      end

      # ===== SESSION =====
      def create_checkout_session(
        user_id:,
        product_id:,
        success_url: nil,
        cancel_url: nil,
        coupon: nil,
        platform: AuthConstants::Platform::WEB
      )
        with_stripe_error("Create Checkout Session") do
          user = User.find(user_id)
          product = Payment::Product.find(product_id)

          meta = {
            user_id: user.id,
            product_id: product.id
          }

          default_success_url, default_cancel_url = default_checkout_urls(platform)
          resolved_success_url = success_url.presence || default_success_url
          unless resolved_success_url.include?("{CHECKOUT_SESSION_ID}")
            delimiter = resolved_success_url.include?("?") ? "&" : "?"
            resolved_success_url = "#{resolved_success_url}#{delimiter}session_id={CHECKOUT_SESSION_ID}"
          end

          checkout_params = {
            customer: user.stripe_customer,
            line_items: [ {
              price: product.stripe_price_id,
              quantity: 1
            } ],
            mode: product.recurring? ? PaymentConstants::StripeMode::SUBSCRIPTION : PaymentConstants::StripeMode::PAYMENT,
            success_url: resolved_success_url,
            cancel_url: cancel_url.presence || default_cancel_url,
            metadata: meta
          }

          if coupon.present?
            stripe_coupon_id = CouponService.ensure_stripe_coupon(coupon)
            if stripe_coupon_id.blank?
              Rails.logger.error("#{STRIPE_LOG_PREFIX} Aborting checkout session: failed to sync coupon #{coupon.code} to Stripe")
              return { error: MessageService::Payment.t(MessageService::Payment::COUPON_SYNC_FAILED) }
            end

            checkout_params[:discounts] = [ { coupon: stripe_coupon_id } ]
            meta[:coupon_id] = coupon.id
          end

          if product.recurring? && coupon.present? && coupon.calculate_discount(product)[:final_amount].to_i.zero?
            checkout_params[:payment_method_collection] = "if_required"
          end

          if product.recurring?
            checkout_params[:subscription_data] = {
              metadata: meta.dup
            }
          else
            checkout_params[:payment_intent_data] = {
              metadata: meta.dup
            }
          end

          session = create_stripe_checkout_session_with_recovery(
            user: user,
            coupon: coupon,
            checkout_params: checkout_params
          )

          { checkout_url: session.url, session_id: session.id }
        end
      end

      def get_session(session_id, user_id: nil)
        with_stripe_error("Get Session") do
          session = Stripe::Checkout::Session.retrieve(session_id)
          if user_id.present? && !session_owned_by_user?(session, user_id)
            Rails.logger.warn("#{STRIPE_LOG_PREFIX} Blocked cross-user session lookup: session=#{session_id} user=#{user_id}")
            return { error: MessageService::Payment.t(MessageService::Payment::SESSION_NOT_FOUND) }
          end

          if session.status == "complete" || session.payment_status == PaymentConstants::StripeStatus::PAID
            handle_checkout_completed(session)
          end
          { status: session.status, payment_status: session.payment_status }
        end
      end

      # ===== SUBSCRIPTION =====
      def cancel_subscription(subscription_id)
        with_stripe_error("Cancel Subscription") do
          subscription = Stripe::Subscription.update(
            subscription_id,
            cancel_at_period_end: true
          )

          subscription_cancellation_state(subscription)
        end
      end

      def resume_subscription(subscription_id)
        with_stripe_error("Resume Subscription") do
          subscription = Stripe::Subscription.update(
            subscription_id,
            cancel_at_period_end: false
          )

          subscription_cancellation_state(subscription)
        end
      end

      # ===== PRODUCTS =====
      def create_product(attributes)
        with_stripe_error("Create Product") do
          attributes = normalize_product_attributes(attributes)

          preview = Payment::Product.new(
            name: attributes[:name],
            description: attributes[:description],
            unit_amount: attributes[:unit_amount],
            currency: attributes[:currency],
            interval: attributes[:interval],
            active: attributes.fetch(:active, true),
            code: attributes[:code],
            consumable: ActiveModel::Type::Boolean.new.cast(attributes.fetch(:consumable, false)) == true,
            google_play_product_id: attributes[:google_play_product_id],
            app_store_product_id: attributes[:app_store_product_id],
            stripe_product_id: "preview_prod_#{SecureRandom.hex(8)}",
            stripe_price_id: "preview_price_#{SecureRandom.hex(8)}"
          )
          unless preview.valid?
            return { error: preview.errors.full_messages.to_sentence }
          end

          product_code = attributes[:code].presence || preview.code
          attributes = attributes.merge(code: product_code)

          stripe_product = nil
          stripe_price = nil

          stripe_metadata = {
            code: product_code,
            environment: Rails.env
          }
          stripe_metadata[:google_play_product_id] = attributes[:google_play_product_id] if attributes[:google_play_product_id].present?
          stripe_metadata[:app_store_product_id] = attributes[:app_store_product_id] if attributes[:app_store_product_id].present?

          stripe_product = Stripe::Product.create(
            name: attributes.fetch(:name),
            description: attributes[:description],
            active: attributes.fetch(:active, true),
            metadata: stripe_metadata.compact
          )

          stripe_price = Stripe::Price.create(
            stripe_price_params(stripe_product.id, attributes)
          )

          Stripe::Product.update(stripe_product.id, default_price: stripe_price.id)

          { data: persist_product(stripe_product, stripe_price, attributes) }
        rescue ActiveRecord::ActiveRecordError
          discard_stripe_records(stripe_product&.id, stripe_price&.id)
          raise
        end
      end

      def update_product(product_id, attributes)
        with_stripe_error("Update Product") do
          product = Payment::Product.with_discarded.find(product_id)
          attributes = product_update_attributes(product, attributes)

          if product.free? && attributes[:unit_amount].to_i.positive?
            return { error: "Free products cannot be converted to premium products" }
          end

          if product.premium? && attributes[:unit_amount].to_i.zero?
            return { error: "Premium products cannot be converted to free products" }
          end

          check_product = Payment::Product.with_discarded.find(product_id)
          check_product.assign_attributes(attributes)
          unless check_product.valid?
            return { error: check_product.errors.full_messages.to_sentence }
          end

          prev_metadata = { code: product.code, environment: Rails.env }
          prev_metadata[:google_play_product_id] = product.google_play_product_id if product.google_play_product_id.present?
          prev_metadata[:app_store_product_id] = product.app_store_product_id if product.app_store_product_id.present?

          previous_stripe_product_attributes = {
            name: product.name,
            description: product.description,
            active: product.active,
            metadata: prev_metadata.compact
          }

          play_id = attributes.key?(:google_play_product_id) ? attributes[:google_play_product_id] : product.google_play_product_id
          app_id = attributes.key?(:app_store_product_id) ? attributes[:app_store_product_id] : product.app_store_product_id

          new_metadata = { code: product.code, environment: Rails.env }
          new_metadata[:google_play_product_id] = play_id if play_id.present?
          new_metadata[:app_store_product_id] = app_id if app_id.present?

          Stripe::Product.update(
            product.stripe_product_id,
            name: attributes.fetch(:name),
            description: attributes[:description],
            active: attributes[:active],
            metadata: new_metadata.compact
          )

          unless price_changed?(product, attributes)
            begin
              product.update!(attributes)
            rescue ActiveRecord::ActiveRecordError
              Stripe::Product.update(product.stripe_product_id, previous_stripe_product_attributes)
              raise
            end
            return { data: product }
          end

          old_stripe_price_id = product.stripe_price_id
          stripe_price = Stripe::Price.create(
            stripe_price_params(product.stripe_product_id, attributes)
          )

          Stripe::Product.update(product.stripe_product_id, default_price: stripe_price.id)
          Stripe::Price.update(old_stripe_price_id, active: false)
          begin
            product.update!(attributes.merge(stripe_price_id: stripe_price.id))
          rescue ActiveRecord::ActiveRecordError
            Stripe::Product.update(
              product.stripe_product_id,
              previous_stripe_product_attributes.merge(default_price: old_stripe_price_id)
            )
            Stripe::Price.update(old_stripe_price_id, active: true)
            Stripe::Price.update(stripe_price.id, active: false)
            raise
          end
          { data: product }
        end
      end

      def attach_product(product, attributes)
        with_stripe_error("Attach Stripe Product") do
          merged = product_update_attributes(product, attributes)

          preview = Payment::Product.with_discarded.find(product.id)
          preview.assign_attributes(
            merged.merge(
              stripe_product_id: "preview_prod_#{SecureRandom.hex(8)}",
              stripe_price_id: "preview_price_#{SecureRandom.hex(8)}"
            )
          )
          unless preview.valid?
            return { error: preview.errors.full_messages.to_sentence }
          end

          stripe_metadata = {
            code: product.code,
            environment: Rails.env
          }
          play_id = merged.key?(:google_play_product_id) ? merged[:google_play_product_id] : product.google_play_product_id
          app_id = merged.key?(:app_store_product_id) ? merged[:app_store_product_id] : product.app_store_product_id
          stripe_metadata[:google_play_product_id] = play_id if play_id.present?
          stripe_metadata[:app_store_product_id] = app_id if app_id.present?

          stripe_product = Stripe::Product.create(
            name: merged.fetch(:name),
            description: merged[:description],
            active: merged.fetch(:active, true),
            metadata: stripe_metadata.compact
          )

          stripe_price = Stripe::Price.create(
            stripe_price_params(stripe_product.id, merged)
          )

          Stripe::Product.update(stripe_product.id, default_price: stripe_price.id)

          product.update!(
            merged.merge(
              stripe_product_id: stripe_product.id,
              stripe_price_id: stripe_price.id
            )
          )

          { data: product }
        rescue ActiveRecord::ActiveRecordError
          discard_stripe_records(stripe_product&.id, stripe_price&.id)
          raise
        end
      end

      def deactivate_product_records(product)
        with_stripe_error("Deactivate Stripe Product") do
          discard_stripe_records(product.stripe_product_id, product.stripe_price_id)
          { data: product }
        end
      end

      def discard_product(product_id)
        with_stripe_error("Discard Product") do
          product = Payment::Product.with_discarded.find(product_id)

          discard_stripe_records(product.stripe_product_id, product.stripe_price_id)
          product.update!(active: false)
          product.discard
          { data: product }
        end
      end

      def undiscard_product(product_id)
        with_stripe_error("Undiscard Product") do
          product = Payment::Product.with_discarded.find(product_id)

          Stripe::Product.update(product.stripe_product_id, active: true) if product.stripe_product_id.present?
          Stripe::Price.update(product.stripe_price_id, active: true) if product.stripe_price_id.present?
          product.update!(active: true)
          product.undiscard
          { data: product }
        end
      end

      # ===== COUPONS =====
      def create_coupon(attributes)
        with_stripe_error("Create Coupon") do
          stripe_params = {
            id: attributes[:code].to_s.strip.upcase,
            name: attributes[:title],
            duration: "once"
          }

          if attributes[:coupon_type].to_s == "percentage" || attributes[:coupon_type].to_i == 0
            stripe_params[:percent_off] = attributes[:amount].to_i
          else
            stripe_params[:amount_off] = attributes[:amount].to_i
            stripe_params[:currency] = attributes[:currency] || PaymentConstants::Currency::USD
          end

          stripe_params[:max_redemptions] = attributes[:max_usage].to_i if attributes[:max_usage].to_i.positive?
          if attributes[:expires_at].present?
            epoch = TimeService.to_epoch(attributes[:expires_at])
            stripe_params[:redeem_by] = epoch if epoch
            attributes = attributes.merge(expires_at: TimeService.parse_utc(attributes[:expires_at]))
          end
          if attributes[:metadata].present? && (attributes[:metadata].is_a?(Hash) || attributes[:metadata].respond_to?(:to_h))
            stripe_params[:metadata] = attributes[:metadata].to_h.stringify_keys.transform_values(&:to_s)
          end

          begin
            stripe_coupon = Stripe::Coupon.create(stripe_params)
            attributes = attributes.merge(provider_coupon_id: stripe_coupon.id, provider: PaymentConstants::Provider::STRIPE)
          rescue Stripe::InvalidRequestError => e
            if e.message.include?("already exists")
              attributes = attributes.merge(provider_coupon_id: stripe_params[:id], provider: PaymentConstants::Provider::STRIPE)
            else
              raise
            end
          end

          coupon = Payment::Coupon.new(attributes)
          coupon.save!
          { data: coupon }
        end
      end

      def update_coupon(coupon_id, attributes)
        with_stripe_error("Update Coupon") do
          coupon = Payment::Coupon.with_discarded.find(coupon_id)
          if coupon.provider_coupon_id.present?
            stripe_update_params = {}
            stripe_update_params[:name] = attributes[:title] if attributes[:title].present?
            if attributes.key?(:metadata) && (attributes[:metadata].is_a?(Hash) || attributes[:metadata].respond_to?(:to_h))
              stripe_update_params[:metadata] = attributes[:metadata].to_h.stringify_keys.transform_values(&:to_s)
            end

            if stripe_update_params.any?
              begin
                Stripe::Coupon.update(coupon.provider_coupon_id, stripe_update_params)
              rescue Stripe::StripeError => e
                Rails.logger.warn("#{STRIPE_LOG_PREFIX} Could not update Stripe coupon #{coupon.provider_coupon_id}: #{e.message}")
              end
            end
          end
          coupon.update!(attributes)
          { data: coupon }
        end
      end

      def discard_coupon(coupon_id)
        with_stripe_error("Discard Coupon") do
          coupon = Payment::Coupon.find(coupon_id)
          coupon.discard
          { data: coupon }
        end
      end

      def undiscard_coupon(coupon_id)
        with_stripe_error("Undiscard Coupon") do
          coupon = Payment::Coupon.with_discarded.find(coupon_id)
          CouponService.ensure_stripe_coupon(coupon) if coupon.provider_coupon_id.blank?
          coupon.undiscard
          { data: coupon }
        end
      end

      def destroy_coupon(coupon_id)
        with_stripe_error("Destroy Coupon") do
          coupon = Payment::Coupon.with_discarded.find(coupon_id)
          coupon.destroy!
          { data: coupon }
        end
      end

      def verify_purchase(user:, product:, receipt_data: nil, transaction_id: nil, purchase_token: nil, package_name: nil)
        session_id = transaction_id.presence || receipt_data
        if session_id.blank?
          raise Error::Verification, "Missing Stripe session ID for verification"
        end

        session_result = get_session(session_id, user_id: user.id)
        if session_result[:error]
          raise Error::Verification, session_result[:error]
        end

        purchase = Payment::Purchase.find_by(provider: PaymentConstants::Provider::STRIPE, provider_payment_id: session_id)
        subscription = Payment::Subscription.find_by(provider: PaymentConstants::Provider::STRIPE, provider_subscription_id: session_id)
        access = AccessService.get_active_access(user.id).find_by(product_id: product.id)

        { verified: true, purchase: purchase, subscription: subscription, access: access }
      end

      # ===== WEBHOOK =====

      def supported_webhook_event?(event_type)
        SUPPORTED_WEBHOOK_EVENT_TYPES.include?(event_type)
      end

      def verify_webhook(payload, signature)
        Stripe::Webhook.construct_event(
          payload,
          signature,
          @webhook_secret
        )
      end

      def process_webhook(event)
        event = normalize_webhook_event(event)

        case event.type
        when PaymentConstants::StripeEvent::CHECKOUT_SESSION_COMPLETED,
             PaymentConstants::StripeEvent::CHECKOUT_SESSION_ASYNC_PAYMENT_SUCCEEDED
          handle_checkout_completed(event.data.object)
        when PaymentConstants::StripeEvent::CHECKOUT_SESSION_ASYNC_PAYMENT_FAILED
          handle_checkout_async_payment_failed(event.data.object)
        when PaymentConstants::StripeEvent::CHECKOUT_SESSION_EXPIRED
          handle_checkout_session_expired(event.data.object)
        when PaymentConstants::StripeEvent::CHARGE_REFUNDED
          handle_charge_refunded(event.data.object)
        when PaymentConstants::StripeEvent::CHARGE_DISPUTE_CREATED
          handle_charge_dispute_created(event.data.object)
        when PaymentConstants::StripeEvent::INVOICE_PAYMENT_FAILED
          handle_invoice_payment_failed(event.data.object)
        when PaymentConstants::StripeEvent::PAYMENT_INTENT_PAYMENT_FAILED
          handle_payment_intent_payment_failed(event.data.object)
        when PaymentConstants::StripeEvent::SETUP_INTENT_SETUP_FAILED
          handle_setup_intent_setup_failed(event.data.object)
        when PaymentConstants::StripeEvent::SUBSCRIPTION_CREATED
          handle_subscription_updated(event.data.object)
        when PaymentConstants::StripeEvent::SUBSCRIPTION_UPDATED
          handle_subscription_updated(event.data.object)
        when PaymentConstants::StripeEvent::SUBSCRIPTION_DELETED
          handle_subscription_deleted(event.data.object)
        when PaymentConstants::StripeEvent::SUBSCRIPTION_PAUSED
          handle_subscription_updated(event.data.object)
        when PaymentConstants::StripeEvent::SUBSCRIPTION_RESUMED
          handle_subscription_updated(event.data.object)
        when PaymentConstants::StripeEvent::PRODUCT_UPDATED
          handle_product_updated(event.data.object)
        when PaymentConstants::StripeEvent::PRICE_CREATED
          handle_price_created(event.data.object)
        when PaymentConstants::StripeEvent::PRICE_UPDATED
          handle_price_updated(event.data.object)
        when PaymentConstants::StripeEvent::PRICE_DELETED
          handle_price_deleted(event.data.object)
        when PaymentConstants::StripeEvent::COUPON_CREATED
          handle_coupon_created(event.data.object)
        when PaymentConstants::StripeEvent::COUPON_UPDATED
          handle_coupon_updated(event.data.object)
        when PaymentConstants::StripeEvent::COUPON_DELETED
          handle_coupon_deleted(event.data.object)
        else
          Rails.logger.info(
            "#{STRIPE_LOG_PREFIX} Ignored unsupported webhook event: #{event.type}"
          )
        end

        {
          status: 200,
          event_id: event.id,
          event_type: event.type
        }
      end

      private

      # === Helpers ===

      def normalize_webhook_event(event)
        return event if event.is_a?(Stripe::Event)

        unless event.is_a?(Hash)
          raise Error,
                "Webhook event must be a Stripe::Event or Hash"
        end

        Stripe::Webhook.construct_event_without_verification(
          JSON.generate(event)
        )
      end

      def extract_payment_method_info(payment_method_id)
        return { type: PaymentConstants::StripeStatus::OTHER, details: {} } if payment_method_id.blank?

        begin
          pm = Stripe::PaymentMethod.retrieve(payment_method_id)
          {
            type: pm.type || PaymentConstants::StripeStatus::OTHER,
            details: {
              brand: pm.card&.brand,
              last4: pm.card&.last4,
              exp_month: pm.card&.exp_month,
              exp_year: pm.card&.exp_year,
              country: pm.card&.country,
              funding: pm.card&.funding,
              type: pm.type
            }.compact
          }
        rescue => e
          Rails.logger.warn("#{STRIPE_LOG_PREFIX} Could not retrieve payment method #{payment_method_id}: #{e.message}")
          { type: PaymentConstants::StripeStatus::OTHER, details: {} }
        end
      end

      def with_stripe_error(action, &block)
        yield
      rescue Stripe::StripeError => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} #{action} error: #{e.message}")
        { error: e.message }
      end

      def persist_product(stripe_product, stripe_price, attributes)
        product = Payment::Product.find_or_initialize_by(
          stripe_product_id: stripe_product.id
        )
        product.update!(product_attributes(stripe_product, stripe_price, attributes))
        product
      end

      def product_attributes(stripe_product, stripe_price, attributes)
        attrs = {
          stripe_product_id: stripe_product.id,
          stripe_price_id: stripe_price.id,
          consumable: ActiveModel::Type::Boolean.new.cast(attributes.fetch(:consumable, false)) == true,
          name: attributes.fetch(:name),
          description: attributes[:description],
          unit_amount: attributes.fetch(:unit_amount),
          currency: attributes.fetch(:currency),
          interval: attributes[:interval],
          active: attributes.fetch(:active, true)
        }
        attrs[:google_play_product_id] = attributes[:google_play_product_id] if attributes.key?(:google_play_product_id)
        attrs[:app_store_product_id] = attributes[:app_store_product_id] if attributes.key?(:app_store_product_id)
        attrs[:code] = attributes[:code] if attributes[:code].present?
        attrs
      end

      def discard_stripe_records(stripe_product_id, stripe_price_id)
        Stripe::Product.update(stripe_product_id, active: false) if stripe_product_id.present?
        Stripe::Price.update(stripe_price_id, active: false) if stripe_price_id.present?
      end

      def stripe_price_params(stripe_product_id, attributes)
        params = {
          product: stripe_product_id,
          unit_amount: attributes.fetch(:unit_amount),
          currency: attributes.fetch(:currency)
        }

        interval = stripe_billing_interval(attributes[:interval])
        params[:recurring] = { interval: interval } if interval.present?
        params
      end

      def price_changed?(product, attributes)
        (
          attributes.key?(:unit_amount) &&
            attributes[:unit_amount] != product.unit_amount
        ) ||
          (attributes.key?(:currency) && attributes[:currency] != product.currency) ||
          (
            attributes.key?(:interval) &&
              stripe_billing_interval(attributes[:interval]) != stripe_billing_interval(product.interval)
          )
      end

      def product_update_attributes(product, attributes)
        attrs = {
          unit_amount: attributes.fetch(:unit_amount, product.unit_amount),
          currency: attributes.fetch(:currency, product.currency),
          interval: attributes.fetch(:interval, product.interval),
          name: attributes.fetch(:name, product.name),
          description: attributes.key?(:description) ? attributes[:description] : product.description,
          active: attributes.key?(:active) ? attributes[:active] : product.active,
          consumable: attributes.key?(:consumable) ? (ActiveModel::Type::Boolean.new.cast(attributes[:consumable]) == true) : product.consumable?
        }
        attrs[:google_play_product_id] = attributes[:google_play_product_id] if attributes.key?(:google_play_product_id)
        attrs[:app_store_product_id] = attributes[:app_store_product_id] if attributes.key?(:app_store_product_id)
        normalize_product_attributes(attrs)
      end

      def normalize_product_attributes(attributes)
        attributes = attributes.dup
        attributes[:unit_amount] = attributes[:unit_amount].to_i
        attributes[:interval] = normalized_product_interval(attributes[:unit_amount], attributes[:interval])
        attributes
      end

      def normalized_product_interval(unit_amount, interval)
        unit_amount.to_i.zero? ? nil : interval.presence
      end

      def stripe_billing_interval(interval)
        return nil if interval.blank?

        Payment::Product.intervals.fetch(interval.to_s, interval.to_s)
      end

      def stripe_time(timestamp)
        TimeService.parse_utc(timestamp)
      end

      def stripe_object_id(value)
        value.respond_to?(:id) ? value.id : value
      end

      def subscription_period(subscription)
        subscription_item = subscription_item!(subscription)
        period_start_timestamp = subscription_item.try(:current_period_start) ||
                                  subscription.try(:current_period_start)
        period_end_timestamp = subscription_item.try(:current_period_end) ||
                               subscription.try(:current_period_end)

        if period_start_timestamp.blank? || period_end_timestamp.blank?
          recurring = subscription_item.price&.recurring
          interval = recurring&.interval || PaymentConstants::BillingInterval::MONTH
          period_start_timestamp ||= Time.current.to_i
          duration = case interval.to_s
          when PaymentConstants::BillingInterval::DAY then 1.day
          when PaymentConstants::BillingInterval::WEEK then 1.week
          when PaymentConstants::BillingInterval::YEAR then 1.year
          else 1.month
          end
          period_end_timestamp ||= (Time.at(period_start_timestamp).utc + duration).to_i
        end

        {
          starts_at: stripe_time(period_start_timestamp),
          ends_at: stripe_time(period_end_timestamp)
        }
      end

      def subscription_item!(subscription)
        items = subscription.items&.data || []
        return items.first if items.one?

        raise Error,
              "Stripe subscription #{subscription.id} must have exactly one subscription item"
      end

      def subscription_item_attributes(subscription)
        item = subscription_item!(subscription)
        price = item.price
        recurring = price&.recurring

        if price.blank? || recurring.blank? || price.unit_amount.nil?
          raise Error,
                "Stripe subscription #{subscription.id} has no fixed recurring price"
        end

        {
          provider_subscription_item_id: item.id,
          provider_price_id: price.id,
          currency: subscription.currency || price.currency,
          unit_amount: price.unit_amount,
          quantity: item.quantity || 1,
          interval: recurring.interval,
          interval_count: recurring.interval_count
        }
      end

      def subscription_cancellation_state(subscription)
        {
          subscription_id: subscription.id,
          status: subscription.status,
          cancel_at_period_end: subscription.cancel_at_period_end,
          cancel_at: stripe_time(subscription.cancel_at),
          canceled_at: stripe_time(subscription.canceled_at),
          ended_at: stripe_time(subscription.ended_at)
        }
      end

      def current_subscription(stripe_subscription)
        Stripe::Subscription.retrieve(stripe_subscription.id)
      end

      def sync_subscription(stripe_subscription)
        existing_hint = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::STRIPE,
          provider_subscription_id: stripe_subscription.id
        )
        period = subscription_period(stripe_subscription)

        metadata = (stripe_subscription.try(:metadata)&.to_h || {}).with_indifferent_access
        item_attrs = subscription_item_attributes(stripe_subscription)

        user_candidate_id = existing_hint&.user_id.presence || metadata[:user_id]
        user = User.find_by(id: user_candidate_id) if user_candidate_id.present?
        if user.nil?
          customer_id = stripe_object_id(stripe_subscription.customer)
          user = User.find_by(stripe_customer_id: customer_id) if customer_id.present?
        end

        product_candidate_id = existing_hint&.product_id.presence || metadata[:product_id]
        product = Payment::Product.find_by(id: product_candidate_id) if product_candidate_id.present?
        if product.nil? && item_attrs[:provider_price_id].present?
          product = Payment::Product.find_by(stripe_price_id: item_attrs[:provider_price_id])
        end

        if user.nil? || product.nil?
          Rails.logger.warn("#{STRIPE_LOG_PREFIX} Unable to sync subscription #{stripe_subscription.id}: user=#{user&.id || user_candidate_id || 'unknown'}, product=#{product&.id || product_candidate_id || 'unknown'}")
          return nil
        end

        payment_method_id = stripe_object_id(stripe_subscription.default_payment_method)
        payment_info = extract_payment_method_info(payment_method_id) if payment_method_id.present?

        attrs = {
          **item_attrs,
          provider: PaymentConstants::Provider::STRIPE,
          user: user,
          product: product,
          provider_customer_id: stripe_object_id(stripe_subscription.customer),
          status: stripe_subscription.status,
          started_at: stripe_time(stripe_subscription.start_date),
          current_period_start: period[:starts_at],
          current_period_end: period[:ends_at],
          cancel_at_period_end: stripe_subscription.cancel_at_period_end || false,
          cancel_at: stripe_time(stripe_subscription.cancel_at),
          ended_at: stripe_time(stripe_subscription.ended_at),
          canceled_at: stripe_time(stripe_subscription.canceled_at),
          metadata: clean_subscription_metadata(stripe_subscription.metadata)
        }

        if payment_info.present?
          attrs[:payment_method_id] = payment_method_id
          attrs[:payment_method_type] = payment_info[:type]
          attrs[:payment_method_details] = payment_info[:details]
        end

        subscription = nil
        new_subscription = false
        previous_status = nil
        ownership_mismatch = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            subscription = Payment::Subscription.lock.find_by(
              provider: PaymentConstants::Provider::STRIPE,
              provider_subscription_id: stripe_subscription.id
            )

            if subscription.present? && subscription.user_id != user.id
              Rails.logger.warn(
                "#{STRIPE_LOG_PREFIX} Ignored subscription sync #{stripe_subscription.id}: " \
                "belongs to user=#{subscription.user_id}, payload user=#{user.id}"
              )
              ownership_mismatch = true
              next
            end

            subscription ||= Payment::Subscription.new(
              provider: PaymentConstants::Provider::STRIPE,
              provider_subscription_id: stripe_subscription.id
            )
            new_subscription = subscription.new_record?
            previous_status = subscription.status

            subscription.assign_attributes(attrs)
            subscription.save!

            if %w[active trialing].include?(subscription.status)
              AccessService.grant(
                user_id: subscription.user_id,
                product_id: subscription.product_id,
                expires_at: period[:ends_at]
              )
            elsif subscription.past_due? || subscription.canceled? || subscription.unpaid? || subscription.paused?
              AccessService.revoke_if_unentitled(
                user_id: subscription.user_id,
                product_id: subscription.product_id,
                excluding_subscription_id: subscription.id
              )
            end
          end
        end

        return nil if ownership_mismatch

        if %w[active trialing].include?(subscription.status) && new_subscription
          NotificationService::Center.subscription_created(
            subscription.user,
            subscription.product,
            subscription
          )
        end

        if previous_status.present? &&
            previous_status != PaymentConstants::StripeStatus::PAST_DUE &&
            subscription.past_due?
          NotificationService::Center.payment_failed(
            subscription.user,
            subscription.product,
            subscription
          )
        end

        subscription
      end

      def sync_product(product)
        record = Payment::Product.with_discarded.find_by(
          stripe_product_id: product.id
        )
        if record
          sync_attrs = {
            name: product.name.presence || record.name,
            description: product.description,
            active: product.active
          }

          if product.respond_to?(:metadata) && product.metadata.present?
            metadata = product.metadata.to_h.with_indifferent_access
            sync_attrs[:google_play_product_id] = metadata[:google_play_product_id] if metadata[:google_play_product_id].present?
            sync_attrs[:app_store_product_id] = metadata[:app_store_product_id] if metadata[:app_store_product_id].present?
          end

          record.assign_attributes(sync_attrs)

          if record.save
            if product.active && record.discarded?
              record.undiscard
            elsif !product.active && !record.discarded?
              record.discard
            end
            Rails.logger.info("#{STRIPE_LOG_PREFIX} Product synced: #{product.id}")
          else
            Rails.logger.error("#{STRIPE_LOG_PREFIX} Product sync failed: #{record.errors.full_messages}")
          end
        end

        if product.default_price.present?
          begin
            price = Stripe::Price.retrieve(product.default_price)
            sync_price(price)
          rescue => e
            Rails.logger.warn("#{STRIPE_LOG_PREFIX} Could not sync default price: #{e.message}")
          end
        end
      end

      def sync_price(price)
        normalized_currency = price.currency.to_s.downcase
        unless Payment::Product.currencies.key?(normalized_currency)
          Rails.logger.warn(
            "#{STRIPE_LOG_PREFIX} Ignored price sync: Unsupported currency #{price.currency} for price #{price.id}"
          )
          return
        end

        stripe_product = Stripe::Product.retrieve(price.product)
        record = Payment::Product.with_discarded.find_or_initialize_by(
          stripe_product_id: price.product
        )

        if record.persisted? && stripe_product.respond_to?(:default_price) && stripe_product.default_price.present? && stripe_product.default_price != price.id
          Rails.logger.info(
            "#{STRIPE_LOG_PREFIX} Ignored price sync: Price #{price.id} is not default price (#{stripe_product.default_price}) for product #{stripe_product.id}"
          )
          return
        end

        if record.persisted? && record.free? && price.unit_amount.to_i.positive?
          Rails.logger.warn(
            "#{STRIPE_LOG_PREFIX} Ignored price sync: Free product #{record.id} cannot be converted to premium via Stripe price #{price.id}"
          )
          return
        end

        if record.persisted? && record.premium? && price.unit_amount.to_i.zero?
          Rails.logger.warn(
            "#{STRIPE_LOG_PREFIX} Ignored price sync: Premium product #{record.id} cannot be converted to free via Stripe price #{price.id}"
          )
          return
        end

        inactive_in_stripe = !stripe_product&.active || !price.active

        if record.new_record? && inactive_in_stripe
          Rails.logger.info(
            "#{STRIPE_LOG_PREFIX} Ignored price sync: Inactive Stripe price #{price.id} has no linked local product"
          )
          return
        end

        metadata = stripe_product&.metadata.to_h.with_indifferent_access if stripe_product.respond_to?(:metadata) && stripe_product&.metadata.present?

        if record.new_record? && metadata.present?
          metadata_code = metadata[:code]
          record.code = metadata_code if metadata_code.present?
        end

        sync_attrs = {
          stripe_price_id: price.id,
          name: stripe_product&.name.presence || record.name.presence || "Product #{price.product}",
          description: stripe_product&.description,
          unit_amount: price.unit_amount,
          currency: normalized_currency,
          interval: normalized_product_interval(price.unit_amount, price.recurring&.interval),
          active: !inactive_in_stripe
        }

        if metadata.present?
          sync_attrs[:google_play_product_id] = metadata[:google_play_product_id] if metadata[:google_play_product_id].present?
          sync_attrs[:app_store_product_id] = metadata[:app_store_product_id] if metadata[:app_store_product_id].present?
        end

        record.assign_attributes(sync_attrs)

        if record.save
          if inactive_in_stripe && !record.discarded?
            record.discard
          elsif !inactive_in_stripe && record.discarded?
            record.undiscard
          end
          Rails.logger.info("#{STRIPE_LOG_PREFIX} Price synced: #{price.id} for product #{price.product}")
        else
          Rails.logger.error("#{STRIPE_LOG_PREFIX} Price sync failed: #{record.errors.full_messages}")
        end
      end

      # === Webhooks ===

      def handle_product_updated(product)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Product updated: #{product.id}")
        sync_product(product)
      end

      def handle_price_created(price)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Price created: #{price.id}")
        sync_price(price)
      end

      def handle_price_updated(price)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Price updated: #{price.id}")
        sync_price(price)
      end

      def handle_price_deleted(price)
        record = Payment::Product.find_by(stripe_price_id: price.id)
        return unless record

        record.update!(active: false)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Price deleted: #{price.id}")
      end

      def handle_checkout_completed(session)
        metadata = (session.try(:metadata)&.to_h || {}).with_indifferent_access
        user_id = metadata[:user_id]
        product_id = metadata[:product_id]
        coupon_id = metadata[:coupon_id]

        user = User.find_by(id: user_id)
        if user.nil? && session.customer.present?
          user = User.find_by(stripe_customer_id: stripe_object_id(session.customer))
        end

        prefetched_stripe_sub = nil
        product = Payment::Product.find_by(id: product_id)
        if product.nil? && session.mode == PaymentConstants::StripeMode::SUBSCRIPTION && session.subscription.present?
          begin
            prefetched_stripe_sub = Stripe::Subscription.retrieve(stripe_object_id(session.subscription))
            price_id = prefetched_stripe_sub.items&.data&.first&.price&.id
            product = Payment::Product.find_by(stripe_price_id: price_id) if price_id
          rescue Stripe::StripeError => e
            Rails.logger.warn("#{STRIPE_LOG_PREFIX} Could not retrieve subscription #{session.subscription} for product lookup: #{e.message}")
          end
        end

        if user.nil? || product.nil?
          Rails.logger.warn("#{STRIPE_LOG_PREFIX} Unable to handle completed checkout session #{session.id}: user=#{user&.id || user_id || 'unknown'}, product=#{product&.id || product_id || 'unknown'}")
          return
        end

        user_id = user.id
        product_id = product.id

        if session.mode == PaymentConstants::StripeMode::SUBSCRIPTION
          subscription_id = stripe_object_id(session.subscription)
          if subscription_id.blank?
            Rails.logger.warn("#{STRIPE_LOG_PREFIX} Ignored completed subscription Checkout Session #{session.id} without subscription ID")
            return
          end

          stripe_sub = prefetched_stripe_sub || Stripe::Subscription.retrieve(subscription_id)
          period = subscription_period(stripe_sub)
          item_attrs = subscription_item_attributes(stripe_sub)
          payment_method_id = stripe_object_id(stripe_sub.default_payment_method)
          payment_info = extract_payment_method_info(payment_method_id)

          subscription = nil
          new_subscription = false
          skip_fulfillment = false

          with_record_not_unique_retry do
            ActiveRecord::Base.transaction do
              user.lock!
              subscription = Payment::Subscription.lock.find_by(
                provider: PaymentConstants::Provider::STRIPE,
                provider_subscription_id: stripe_sub.id
              )

              if subscription.present? && subscription.user_id != user_id
                Rails.logger.warn(
                  "#{STRIPE_LOG_PREFIX} Ignored checkout subscription #{stripe_sub.id}: " \
                  "belongs to user=#{subscription.user_id}, session user=#{user_id}"
                )
                skip_fulfillment = true
                next
              end

              subscription ||= Payment::Subscription.new(
                provider: PaymentConstants::Provider::STRIPE,
                provider_subscription_id: stripe_sub.id
              )
              new_subscription = subscription.new_record?

              subscription.assign_attributes(
                **item_attrs,
                provider: PaymentConstants::Provider::STRIPE,
                user_id: user_id,
                product_id: product_id,
                provider_customer_id: stripe_object_id(stripe_sub.customer),
                status: stripe_sub.status,
                started_at: stripe_time(stripe_sub.start_date),
                current_period_start: period[:starts_at],
                current_period_end: period[:ends_at],
                cancel_at_period_end: stripe_sub.cancel_at_period_end || false,
                cancel_at: stripe_time(stripe_sub.cancel_at),
                ended_at: stripe_time(stripe_sub.ended_at),
                canceled_at: stripe_time(stripe_sub.canceled_at),
                payment_method_id: payment_method_id,
                payment_method_type: payment_info[:type],
                payment_method_details: payment_info[:details],
                metadata: clean_subscription_metadata(stripe_sub.metadata)
              )

              subscription.save!

              if coupon_id.present?
                coupon = Payment::Coupon.find_by(id: coupon_id)
                if coupon
                  CouponService.apply_to_checkout!(
                    user: user,
                    product: product,
                    coupon: coupon,
                    payment_id: subscription.id,
                    payment_type: :subscription
                  )
                end
              end

              if %w[active trialing].include?(subscription.status)
                AccessService.grant(
                  user_id: user_id,
                  product_id: product_id,
                  expires_at: period[:ends_at]
                )
              end
            end
          end

          return if skip_fulfillment

          if %w[active trialing].include?(subscription.status) && new_subscription
            NotificationService::Center.subscription_created(
              user,
              product,
              subscription
            )
          end
        else
          unless session.payment_status == PaymentConstants::StripeStatus::PAID
            Rails.logger.warn(
              "#{STRIPE_LOG_PREFIX} Ignored unpaid completed Checkout Session: #{session.id}"
            )
            return
          end

          payment_intent_id = stripe_object_id(session.payment_intent)
          if payment_intent_id.blank?
            Rails.logger.warn(
              "#{STRIPE_LOG_PREFIX} Ignored completed Checkout Session #{session.id} without payment_intent"
            )
            return
          end

          pi = Stripe::PaymentIntent.retrieve(payment_intent_id)
          payment_method_id = stripe_object_id(pi.payment_method)
          payment_info = extract_payment_method_info(payment_method_id)

          purchase = nil
          new_purchase = false
          skip_fulfillment = false

          with_record_not_unique_retry do
            ActiveRecord::Base.transaction do
              user.lock!
              purchase = Payment::Purchase.lock.find_by(
                provider: PaymentConstants::Provider::STRIPE,
                provider_payment_id: payment_intent_id
              )

              if purchase.present? && purchase.user_id != user_id
                Rails.logger.warn(
                  "#{STRIPE_LOG_PREFIX} Ignored checkout payment #{payment_intent_id}: " \
                  "belongs to user=#{purchase.user_id}, session user=#{user_id}"
                )
                skip_fulfillment = true
                next
              end

              if purchase&.refunded?
                Rails.logger.warn(
                  "#{STRIPE_LOG_PREFIX} Ignored checkout completion for refunded purchase #{payment_intent_id}"
                )
                skip_fulfillment = true
                next
              end

              purchase ||= Payment::Purchase.new(
                provider: PaymentConstants::Provider::STRIPE,
                provider_payment_id: payment_intent_id
              )
              new_purchase = purchase.new_record?

              purchase.assign_attributes(
                provider: PaymentConstants::Provider::STRIPE,
                user_id: user_id,
                product_id: product_id,
                unit_amount: [ pi.amount.to_i, 0 ].max,
                currency: pi.currency,
                status: pi.status,
                provider_charge_id: stripe_object_id(pi.latest_charge),
                provider_customer_id: stripe_object_id(pi.customer),
                client_secret: pi.client_secret,
                amount_received: [ pi.amount_received.to_i, 0 ].max,
                amount_capturable: [ pi.amount_capturable.to_i, 0 ].max,
                paid_at: pi.amount_received.to_i > 0 ? Time.at(pi.created).utc : nil,
                payment_method_id: payment_method_id,
                payment_method_type: payment_info[:type],
                payment_method_details: payment_info[:details],
                metadata: clean_purchase_metadata(pi.metadata)
              )

              purchase.save!

              if coupon_id.present?
                coupon = Payment::Coupon.find_by(id: coupon_id)
                if coupon
                  CouponService.apply_to_checkout!(
                    user: user,
                    product: product,
                    coupon: coupon,
                    payment_id: purchase.id,
                    payment_type: :purchase
                  )
                end
              end

              if purchase.succeeded?
                AccessService.grant(
                  user_id: user_id,
                  product_id: product_id,
                  expires_at: nil
                )
              end
            end
          end

          return if skip_fulfillment

          if purchase.succeeded? && new_purchase
            NotificationService::Center.payment_success(
              user, product, purchase
            )
          end
        end
      end

      def handle_coupon_created(stripe_coupon)
        coupon = Payment::Coupon.with_discarded.find_by(provider_coupon_id: stripe_coupon.id) ||
                 Payment::Coupon.with_discarded.find_by(code: stripe_coupon.id.to_s.strip.upcase)
        if coupon
          merged_metadata = clean_coupon_metadata(coupon.metadata.to_h.merge(stripe_coupon.metadata&.to_h || {}))
          coupon.update!(
            provider_coupon_id: stripe_coupon.id,
            title: stripe_coupon.name.presence || coupon.title,
            active: stripe_coupon.valid,
            metadata: merged_metadata
          )
          Rails.logger.info("#{STRIPE_LOG_PREFIX} Linked existing coupon from webhook: #{coupon.code} (Stripe ID: #{stripe_coupon.id})")
          return
        end

        c_type = stripe_coupon.percent_off.present? ? :percentage : :fixed
        c_amount = stripe_coupon.percent_off || stripe_coupon.amount_off || 0

        cleaned_code = stripe_coupon.id.to_s.strip.upcase.gsub(/[^A-Z0-9]/, "")
        cleaned_code = cleaned_code.ljust(6, "0") if cleaned_code.length < 6

        coupon = Payment::Coupon.new(
          provider: PaymentConstants::Provider::STRIPE,
          provider_coupon_id: stripe_coupon.id,
          title: stripe_coupon.name.presence || stripe_coupon.id,
          code: cleaned_code,
          coupon_type: c_type,
          amount: c_amount,
          currency: stripe_coupon.currency.presence || PaymentConstants::Currency::USD,
          max_usage: stripe_coupon.max_redemptions || 0,
          expires_at: stripe_coupon.redeem_by ? Time.at(stripe_coupon.redeem_by) : nil,
          active: stripe_coupon.valid,
          metadata: clean_coupon_metadata(stripe_coupon.metadata&.to_h || {})
        )
        coupon.save!
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Coupon created from webhook: #{coupon.code} (Stripe ID: #{stripe_coupon.id})")
      rescue => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} Failed to handle coupon created webhook: #{e.message}")
      end

      def handle_coupon_updated(stripe_coupon)
        coupon = Payment::Coupon.with_discarded.find_by(provider_coupon_id: stripe_coupon.id) ||
                 Payment::Coupon.with_discarded.find_by(code: stripe_coupon.id.to_s.strip.upcase)
        return unless coupon

        attrs = {
          provider_coupon_id: stripe_coupon.id,
          title: stripe_coupon.name.presence || coupon.title,
          active: stripe_coupon.valid
        }
        if stripe_coupon.metadata.present?
          attrs[:metadata] = clean_coupon_metadata(coupon.metadata.to_h.merge(stripe_coupon.metadata.to_h))
        end

        coupon.update!(attrs)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Coupon updated from webhook: #{coupon.code}")
      rescue => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} Failed to handle coupon updated webhook: #{e.message}")
      end

      def handle_coupon_deleted(stripe_coupon)
        coupon = Payment::Coupon.with_discarded.find_by(provider_coupon_id: stripe_coupon.id) ||
                 Payment::Coupon.with_discarded.find_by(code: stripe_coupon.id.to_s.strip.upcase)
        return unless coupon

        coupon.destroy!
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Coupon permanently deleted from webhook: #{coupon.code}")
      rescue => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} Failed to handle coupon deleted webhook: #{e.message}")
      end

      def handle_invoice_payment_failed(invoice)
        subscription_id = invoice_subscription_id(invoice)
        return if subscription_id.blank?

        existing_subscription = Payment::Subscription.find_by(
          provider: PaymentConstants::Provider::STRIPE,
          provider_subscription_id: subscription_id
        )
        was_past_due = existing_subscription&.past_due? == true

        stripe_sub = Stripe::Subscription.retrieve(subscription_id)
        subscription = sync_subscription(stripe_sub)
        return unless subscription&.user && subscription&.product

        # sync_subscription emits payment_failed on first transition into past_due.
        # Notify here when initial payment fails (incomplete) or on repeat past_due attempts.
        if was_past_due || !subscription.past_due?
          NotificationService::Center.payment_failed(
            subscription.user,
            subscription.product,
            subscription
          )
        end
      rescue StandardError => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} Invoice payment failed handling failed: #{e.message}")
      end

      def handle_payment_intent_payment_failed(payment_intent)
        metadata = (payment_intent.try(:metadata)&.to_h || {}).with_indifferent_access
        user, product = resolve_user_and_product(
          user_id: metadata[:user_id],
          product_id: metadata[:product_id],
          customer_id: stripe_object_id(payment_intent.try(:customer))
        )

        last_error = payment_intent.try(:last_payment_error)
        error_details = {
          failure_code: last_error.try(:code),
          decline_code: last_error.try(:decline_code),
          failure_message: last_error.try(:message)
        }.compact

        Rails.logger.warn(
          "#{STRIPE_LOG_PREFIX} PaymentIntent failed: id=#{payment_intent.id} " \
          "user=#{user&.id || metadata[:user_id] || 'unknown'} " \
          "product=#{product&.id || metadata[:product_id] || 'unknown'} " \
          "details=#{error_details.to_json}"
        )

        return if user.nil? || product.nil?

        status_value = payment_intent.try(:status).to_s
        resolved_status = Payment::Purchase.statuses.values.include?(status_value) ? status_value : PaymentConstants::PurchaseStatus::REQUIRES_PAYMENT_METHOD
        notified = false

        with_record_not_unique_retry do
          ActiveRecord::Base.transaction do
            user.lock!
            purchase = Payment::Purchase.lock.find_by(
              provider: PaymentConstants::Provider::STRIPE,
              provider_payment_id: payment_intent.id
            )

            if purchase.present? && purchase.user_id != user.id
              Rails.logger.warn(
                "#{STRIPE_LOG_PREFIX} Ignored payment_intent.payment_failed #{payment_intent.id}: " \
                "belongs to user=#{purchase.user_id}, payload user=#{user.id}"
              )
              next
            end

            if purchase&.succeeded?
              Rails.logger.warn(
                "#{STRIPE_LOG_PREFIX} Ignored out-of-order payment_intent.payment_failed for succeeded purchase #{payment_intent.id}"
              )
              next
            end

            purchase ||= Payment::Purchase.new(
              provider: PaymentConstants::Provider::STRIPE,
              provider_payment_id: payment_intent.id
            )

            existing_metadata = purchase.metadata.respond_to?(:to_h) ? purchase.metadata.to_h : {}
            merged_metadata = existing_metadata.merge(payment_intent.try(:metadata)&.to_h || {}).merge(error_details.stringify_keys)

            purchase.assign_attributes(
              provider: PaymentConstants::Provider::STRIPE,
              user_id: user.id,
              product_id: product.id,
              unit_amount: [ payment_intent.try(:amount).to_i, 0 ].max,
              currency: payment_intent.try(:currency).presence || product.currency,
              status: resolved_status,
              provider_customer_id: stripe_object_id(payment_intent.try(:customer)),
              amount_received: [ payment_intent.try(:amount_received).to_i, 0 ].max,
              amount_capturable: [ payment_intent.try(:amount_capturable).to_i, 0 ].max,
              metadata: clean_purchase_metadata(merged_metadata)
            )
            purchase.save!
            notified = true
          end
        end

        NotificationService::Center.payment_failed(user, product, nil) if notified
      rescue StandardError => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} PaymentIntent failed handling failed: #{e.message}")
      end

      def handle_checkout_async_payment_failed(session)
        metadata = (session.try(:metadata)&.to_h || {}).with_indifferent_access
        user, product = resolve_user_and_product(
          user_id: metadata[:user_id],
          product_id: metadata[:product_id],
          customer_id: stripe_object_id(session.try(:customer))
        )

        Rails.logger.warn(
          "#{STRIPE_LOG_PREFIX} Async checkout payment failed: session=#{session.id} " \
          "user=#{user&.id || metadata[:user_id] || 'unknown'}"
        )

        if session.try(:payment_intent).present?
          pi_id = stripe_object_id(session.payment_intent)
          purchase = Payment::Purchase.find_by(
            provider: PaymentConstants::Provider::STRIPE,
            provider_payment_id: pi_id
          )
          if purchase
            ActiveRecord::Base.transaction do
              purchase.user.lock!
              purchase.lock!
              if !purchase.succeeded?
                purchase.update!(status: PaymentConstants::PurchaseStatus::CANCELED)
              end
            end
          end
        end

        NotificationService::Center.payment_failed(user, product, nil) if user && product
      rescue StandardError => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} Async checkout failed handling failed: #{e.message}")
      end

      def handle_charge_refunded(charge)
        charge_id = stripe_object_id(charge.try(:id))
        payment_intent_id = stripe_object_id(charge.try(:payment_intent))
        purchase = find_stripe_purchase(charge_id: charge_id, payment_intent_id: payment_intent_id)

        unless purchase
          Rails.logger.warn(
            "#{STRIPE_LOG_PREFIX} Ignored charge.refunded: no matching purchase for " \
            "charge=#{charge_id || 'unknown'} payment_intent=#{payment_intent_id || 'unknown'}"
          )
          return
        end

        amount_total = charge.try(:amount).to_i
        amount_refunded = [ charge.try(:amount_refunded).to_i, 0 ].max
        refund_time = Time.current

        ActiveRecord::Base.transaction do
          purchase.user.lock!
          purchase.lock!

          base_amount = amount_total.positive? ? amount_total : purchase.unit_amount.to_i
          net_received = [ base_amount - amount_refunded, 0 ].max
          is_full_refund = charge.try(:refunded) == true ||
                           (base_amount.positive? && amount_refunded >= base_amount)

          if is_full_refund || net_received.zero?
            purchase.update!(
              status: PaymentConstants::PurchaseStatus::CANCELED,
              refunded_at: purchase.refunded_at || refund_time,
              canceled_at: purchase.canceled_at || refund_time,
              amount_received: 0
            )
            AccessService.revoke_if_unentitled(
              user_id: purchase.user_id,
              product_id: purchase.product_id,
              excluding_purchase_id: purchase.id
            )
          else
            purchase.update!(
              refunded_at: purchase.refunded_at || refund_time,
              amount_received: net_received
            )
          end
        end
      end

      def handle_charge_dispute_created(dispute)
        charge_id = stripe_object_id(dispute.try(:charge))
        payment_intent_id = stripe_object_id(dispute.try(:payment_intent))
        purchase = find_stripe_purchase(charge_id: charge_id, payment_intent_id: payment_intent_id)

        unless purchase
          Rails.logger.warn(
            "#{STRIPE_LOG_PREFIX} Ignored charge.dispute.created: no matching purchase for " \
            "charge=#{charge_id || 'unknown'} payment_intent=#{payment_intent_id || 'unknown'}"
          )
          return
        end

        dispute_reason = dispute.try(:reason).to_s.strip.presence
        failure_message = dispute_reason ? "Charge disputed: #{dispute_reason}" : "Charge disputed"
        dispute_time = Time.current

        ActiveRecord::Base.transaction do
          purchase.user.lock!
          purchase.lock!

          existing_metadata = purchase.metadata.respond_to?(:to_h) ? purchase.metadata.to_h : {}
          merged_metadata = existing_metadata.merge(
            "failure_code" => "disputed",
            "failure_message" => failure_message
          )

          purchase.update!(
            status: PaymentConstants::PurchaseStatus::CANCELED,
            refunded_at: purchase.refunded_at || dispute_time,
            canceled_at: purchase.canceled_at || dispute_time,
            amount_received: 0,
            metadata: clean_purchase_metadata(merged_metadata)
          )
          AccessService.revoke_if_unentitled(
            user_id: purchase.user_id,
            product_id: purchase.product_id,
            excluding_purchase_id: purchase.id
          )
        end
      end

      def handle_checkout_session_expired(session)
        Rails.logger.info("#{STRIPE_LOG_PREFIX} Checkout session expired: #{session.id}")
      end

      def handle_setup_intent_setup_failed(setup_intent)
        metadata = (setup_intent.try(:metadata)&.to_h || {}).with_indifferent_access
        user, product = resolve_user_and_product(
          user_id: metadata[:user_id],
          product_id: metadata[:product_id],
          customer_id: stripe_object_id(setup_intent.try(:customer))
        )
        if product.nil? && user.present?
          product = user.subscriptions.order(created_at: :desc).first&.product
        end

        last_error = setup_intent.try(:last_setup_error)
        error_details = {
          failure_code: last_error.try(:code),
          decline_code: last_error.try(:decline_code),
          failure_message: last_error.try(:message)
        }.compact

        Rails.logger.warn(
          "#{STRIPE_LOG_PREFIX} SetupIntent failed: id=#{setup_intent.id} " \
          "user=#{user&.id || metadata[:user_id] || 'unknown'} " \
          "product=#{product&.id || metadata[:product_id] || 'unknown'} " \
          "details=#{error_details.to_json}"
        )

        NotificationService::Center.payment_failed(user, product, nil) if user && product
      rescue StandardError => e
        Rails.logger.error("#{STRIPE_LOG_PREFIX} SetupIntent failed handling failed: #{e.message}")
      end

      def handle_subscription_updated(stripe_subscription)
        sync_subscription(current_subscription(stripe_subscription))
      end

      def handle_subscription_deleted(stripe_subscription)
        subscription = sync_subscription(stripe_subscription)
        return unless subscription

        ActiveRecord::Base.transaction do
          subscription.user.lock!
          subscription.lock!
          subscription.update!(
            status: PaymentConstants::SubscriptionStatus::CANCELED,
            canceled_at: subscription.canceled_at || Time.current,
            ended_at: subscription.ended_at || Time.current
          )
          AccessService.revoke_if_unentitled(
            user_id: subscription.user_id,
            product_id: subscription.product_id,
            excluding_subscription_id: subscription.id
          )
        end
      end

      def create_stripe_checkout_session_with_recovery(user:, coupon:, checkout_params:)
        retried_customer = false
        retried_coupon = false

        begin
          Stripe::Checkout::Session.create(checkout_params)
        rescue Stripe::InvalidRequestError => e
          if !retried_customer && e.message.include?("No such customer")
            user.update!(stripe_customer_id: nil)
            recreated = create_customer(user: user)
            raise e if recreated[:error]

            checkout_params[:customer] = recreated[:customer_id]
            retried_customer = true
            retry
          elsif !retried_coupon && coupon.present? && e.message.include?("No such coupon")
            coupon.update_column(:provider_coupon_id, nil)
            new_coupon_id = CouponService.ensure_stripe_coupon(coupon, raise_on_error: true)
            raise e if new_coupon_id.blank?

            checkout_params[:discounts] = [ { coupon: new_coupon_id } ]
            retried_coupon = true
            retry
          end

          raise
        end
      end

      def session_owned_by_user?(session, user_id)
        metadata = (session.try(:metadata)&.to_h || {}).with_indifferent_access
        return true if metadata[:user_id].present? && metadata[:user_id].to_s == user_id.to_s

        expected_user = User.find_by(id: user_id)
        session_customer_id = stripe_object_id(session.try(:customer))
        expected_user&.stripe_customer_id.present? &&
          session_customer_id.present? &&
          session_customer_id == expected_user.stripe_customer_id
      end

      def find_stripe_purchase(charge_id:, payment_intent_id:)
        if charge_id.present?
          found = Payment::Purchase.find_by(
            provider: PaymentConstants::Provider::STRIPE,
            provider_charge_id: charge_id
          )
          return found if found
        end

        return nil if payment_intent_id.blank?

        Payment::Purchase.find_by(
          provider: PaymentConstants::Provider::STRIPE,
          provider_payment_id: payment_intent_id
        )
      end

      def invoice_subscription_id(invoice)
        stripe_object_id(invoice.try(:subscription)) ||
          stripe_object_id(invoice.try(:parent)&.try(:subscription_details)&.try(:subscription))
      end

      def resolve_user_and_product(user_id:, product_id:, customer_id:)
        user = User.find_by(id: user_id) if user_id.present?
        if user.nil? && customer_id.present?
          user = User.find_by(stripe_customer_id: customer_id)
        end

        product = Payment::Product.find_by(id: product_id) if product_id.present?
        [ user, product ]
      end

      # Whitelists incoming Stripe subscription metadata strictly to known Payment::Subscription::Metadata attributes.
      # Prevents duplicate database foreign keys ('user_id', 'product_id') and undeclared provider tags
      # from entering JSON metadata (Law U14 & U19).
      def default_checkout_urls(platform)
        if platform.to_s != AuthConstants::Platform::WEB
          return [
            client_redirect_url("#{MOBILE_RETURN_PATH}?status=success&session_id={CHECKOUT_SESSION_ID}"),
            client_redirect_url("#{MOBILE_RETURN_PATH}?status=cancel")
          ]
        end

        [
          client_redirect_url(SettingService.get(SettingConstants::Keys::PAYMENT_STRIPE_SUCCESS_PATH)),
          client_redirect_url(SettingService.get(SettingConstants::Keys::PAYMENT_STRIPE_CANCEL_PATH))
        ]
      end

      def client_redirect_url(path)
        base = AppConfig::CLIENT_BASE_URL.to_s.chomp("/")
        suffix = path.to_s.start_with?("/") ? path.to_s : "/#{path}"
        "#{base}#{suffix}"
      end

      def clean_subscription_metadata(raw_metadata)
        return {} if raw_metadata.blank?

        known_keys = Payment::Subscription::Metadata.attribute_names.to_set
        raw_metadata.to_h.stringify_keys.slice(*known_keys)
      end

      # Whitelists incoming Stripe payment intent metadata strictly to known Payment::Purchase::Metadata attributes.
      # Prevents duplicate database foreign keys ('user_id', 'product_id') and undeclared provider tags
      # from entering JSON metadata (Law U14 & U19).
      def clean_purchase_metadata(raw_metadata)
        return {} if raw_metadata.blank?

        known_keys = Payment::Purchase::Metadata.attribute_names.to_set
        raw_metadata.to_h.stringify_keys.slice(*known_keys)
      end

      # Sanitizes incoming Stripe coupon metadata.
      # Whitelists strictly to known Payment::Coupon::Metadata attributes:
      # - 'status': remote sync lifecycle status ('pending', 'processing', 'succeeded', 'failed')
      # - 'sync_error': error message if remote synchronization failed
      # - 'failed_at': ISO 8601 timestamp when remote sync failed
      # - 'synced_at': ISO 8601 timestamp when remote sync completed
      # This prevents arbitrary third-party tags on Stripe coupons from triggering ActiveModel validation errors.
      def clean_coupon_metadata(raw_metadata)
        return {} if raw_metadata.blank?

        known_keys = Payment::Coupon::Metadata.attribute_names.to_set
        raw_metadata.to_h.stringify_keys.slice(*known_keys)
      end
    end
  end
end
