# app/controllers/v1/payment/payments_controller.rb
class V1::Payment::PaymentsController < V1::ApplicationController
  # POST /payment/session
  def create
    product = Payment::Product.active.find(payment_params[:product_id])

    # Check if user already has an active or trialing subscription across any product or provider
    if product.recurring? && current_user.subscriptions.active_or_trialing.exists?
      render_json_response(
        status_code: 422,
        message: payment_message(MessageService::Payment::ALREADY_SUBSCRIBED),
        error: payment_message(MessageService::Payment::ACTIVE_SUBSCRIPTION_EXISTS)
      )
      return
    end

    coupon = nil
    validation = nil
    if payment_params[:coupon_code].present?
      validation = CouponService.validate(
        user: current_user,
        product: product,
        code: payment_params[:coupon_code]
      )

      unless validation[:valid]
        render_json_response(
          status_code: 422,
          message: payment_message(MessageService::Payment::COUPON_INVALID),
          error: payment_message(validation[:error])
        )
        return
      end

      coupon = validation[:coupon]
    end

    # Direct access provision for free products or 100% discounted one-time products (bypassing Stripe).
    # Recurring products with coupons proceed to Stripe Checkout so payment details are collected for renewals.
    if product.free? || (product.one_time? && coupon.present? && validation[:final_amount].to_i.zero?)
      already_has_access = false
      response_data = nil

      begin
        ActiveRecord::Base.transaction do
          current_user.with_lock do
            if AccessService.has_access?(user_id: current_user.id, product_id: product.id)
              already_has_access = true
              next
            end

            if coupon.present?
              coupon.reload
              unless coupon.active? && coupon.kept? && !coupon.expired?
                raise Payment::Providers::Error, payment_message(MessageService::Payment::COUPON_INVALID)
              end

              purchase = Payment::Purchase.create!(
                user: current_user,
                product: product,
                provider: PaymentConstants::Provider::STRIPE,
                provider_payment_id: "free_coupon_#{SecureRandom.hex(12)}",
                unit_amount: 0,
                amount_received: 0,
                amount_capturable: 0,
                currency: product.currency,
                status: PaymentConstants::PurchaseStatus::SUCCEEDED,
                paid_at: Time.current,
                metadata: { "coupon_id" => coupon.id }
              )

              CouponService.apply_to_checkout!(
                user: current_user,
                product: product,
                coupon: coupon,
                payment_id: purchase.id,
                payment_type: :purchase,
                original_amount: product.unit_amount.to_i,
                currency: product.currency
              )
            end

            access = AccessService.grant(
              user_id: current_user.id,
              product_id: product.id
            )

            response_data = {
              free_access_granted: true,
              product_id: product.id,
              access_id: access.id
            }

            if coupon.present?
              response_data[:coupon_code] = coupon.code
              response_data[:discount_amount] = validation[:discount_amount]
            end
          end
        end
      rescue Payment::Providers::Error => error
        render_json_response(
          status_code: 422,
          message: payment_message(MessageService::Payment::COUPON_INVALID),
          error: error.message
        )
        return
      end

      if already_has_access
        render_json_response(
          status_code: 422,
          message: payment_message(MessageService::Payment::ALREADY_SUBSCRIBED),
          error: payment_message(MessageService::Payment::ACTIVE_ACCESS_EXISTS)
        )
        return
      end

      render_json_response(
        status_code: 200,
        message: payment_message(MessageService::Payment::FREE_ACCESS_GRANTED),
        data: response_data
      )
      return
    end

    if iap_required_on_platform?
      render_json_response(
        status_code: 422,
        message: payment_message(MessageService::Payment::CHECKOUT_CREATE_FAILED),
        error: payment_message(MessageService::Payment::IAP_REQUIRED_ON_PLATFORM)
      )
      return
    end

    unless product.available_on_stripe?
      render_json_response(
        status_code: 422,
        message: payment_message(MessageService::Payment::CHECKOUT_CREATE_FAILED),
        error: payment_message(MessageService::Payment::STRIPE_NOT_SUPPORTED)
      )
      return
    end

    checkout_kwargs = {
      user_id: current_user.id,
      product_id: product.id,
      success_url: payment_params[:success_url],
      cancel_url: payment_params[:cancel_url],
      platform: platform_session
    }
    checkout_kwargs[:coupon] = coupon if coupon.present?

    result = Payment::Providers::Client.create_checkout_session(**checkout_kwargs)

    if result[:error]
      render_json_response(
        status_code: 422,
        message: payment_message(MessageService::Payment::CHECKOUT_CREATE_FAILED),
        error: result[:error]
      )
    else
      render_json_response(
        status_code: 200,
        message: payment_message(MessageService::Payment::CHECKOUT_CREATED),
        data: {
          checkout_url: result[:checkout_url],
          session_id: result[:session_id]
        }
      )
    end
  end

  # GET /payment/session/:session_id
  def read_status
    result = Payment::Providers::Client.get_session(
      status_params[:session_id],
      user_id: current_user.id
    )

    if result[:error]
      render_json_response(
        status_code: 404,
        message: payment_message(MessageService::Payment::SESSION_NOT_FOUND),
        error: result[:error]
      )
    else
      render_json_response(
        status_code: 200,
        message: payment_message(MessageService::Payment::SESSION_STATUS),
        data: result
      )
    end
  end

  # POST /payment/verify
  def create_verify
    result = Payment::IapService.verify_and_provision(
      user: current_user,
      product_id: verify_params[:product_id],
      store_product_id: verify_params[:store_product_id],
      provider: verify_params[:provider],
      transaction_id: verify_params[:transaction_id],
      purchase_token: verify_params[:purchase_token],
      receipt_data: verify_params[:receipt_data],
      package_name: verify_params[:package_name],
      coupon_code: verify_params[:coupon_code]
    )

    if result[:error]
      render_json_response(
        status_code: 422,
        message: payment_message(MessageService::Payment::VERIFICATION_FAILED),
        error: result[:error]
      )
    else
      data = {
        verified: true,
        product_id: result[:product_id],
        provider: result[:provider],
        purchase_id: result[:purchase]&.id,
        subscription_id: result[:subscription]&.id,
        access_id: result[:access]&.id,
        expires_at: result[:access]&.expires_at
      }

      render_json_response(
        status_code: 200,
        message: payment_message(MessageService::Payment::VERIFIED_AND_GRANTED),
        data: data
      )
    end
  end

  private

  def payment_message(key, **options)
    MessageService::Payment.t(key, **options)
  end

  def iap_required_on_platform?
    case platform_session
    when AuthConstants::Platform::IOS
      SettingService.get(SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED) == true
    when AuthConstants::Platform::ANDROID
      SettingService.get(SettingConstants::Keys::PAYMENT_IAP_ANDROID_ENABLED) == true
    else
      false
    end
  end

  def payment_params
    params.permit(:product_id, :success_url, :cancel_url, :coupon_code)
  end

  def status_params
    params.permit(:session_id)
  end

  def verify_params
    params.permit(
      :product_id,
      :store_product_id,
      :provider,
      :transaction_id,
      :purchase_token,
      :receipt_data,
      :package_name,
      :coupon_code
    )
  end
end
