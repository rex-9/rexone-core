# app/controllers/auth/sessions_controller.rb
class Auth::SessionsController < Devise::SessionsController
  include PlatformSession

  LOG_PREFIX = "[Auth]".freeze

  respond_to :json

  skip_before_action :enforce_active_platform_session!, only: [ :create, :token_sign_in, :google_sign_in, :google_sign_in_complete ]

  # GET /peek?email=user@example.com
  def peek_user
    email = peek_params[:email].to_s.strip.downcase

    if email.blank?
      render_json_response(
        status_code: 400,
        message: auth_message(MessageService::Auth::EMAIL_REQUIRED),
        error: auth_message(MessageService::Auth::EMAIL_MISSING)
      )
      return
    end

    user = User.with_discarded.find_by(email: email)

    return if reject_discarded_account!(user)

    render_json_response(
      status_code: 200,
      message: auth_message(MessageService::Auth::USER_EXISTENCE_CHECKED),
      data: {
        user_exists: user.present?,
        confirmed: user&.confirmed? || false
      }
    )
  end

  # POST /signin
  def create
    signin_key = sign_in_params[:signin_key].to_s.strip
    password = sign_in_params[:password]
    user = User.with_discarded.find_by(
      "email = :signin_key OR username = :signin_key",
      signin_key: signin_key
    )

    if user.nil?
      render_json_response(
        status_code: 401,
        message: auth_message(MessageService::Auth::SIGN_IN_FAILED),
        error: auth_message(MessageService::Auth::USER_NOT_FOUND)
      )
      return
    end

    return if reject_discarded_account!(user)

    limiter = PasswordService.new(user.id)
    unless limiter.allowed?
      render_json_response(
        status_code: 429,
        message: auth_message(MessageService::Auth::SIGN_IN_FAILED),
        error: auth_message(
          MessageService::Auth::TOO_MANY_ATTEMPTS_WITH_WAIT,
          seconds: limiter.cooldown_remaining
        ),
        meta: {
          remaining_attempts: 0,
          cooldown_remaining: limiter.cooldown_remaining
        }
      )
      return
    end

    if user.valid_password?(password)
      limiter.record_success

      if user.confirmed?
        token = AppConfig::JWT_TOKEN.call(user)
        signup_active_session!(user: user, token: token)

        NotificationService::Center.sign_in_alert(user)

        render_json_response(
          status_code: 200,
          message: auth_message(MessageService::Auth::SIGNED_IN),
          data: UserSerializer.record(user),
          meta: {
            token: token
          }
        )
      else
        user.send_confirmation_instructions

        render_json_response(
          status_code: 200,
          message: auth_message(
            MessageService::Auth::CONFIRMATION_EMAIL_QUEUED,
            email: user.email
          ),
          meta: { otp_sent: true }
        )
      end
    else
      failure_data = limiter.record_failure
      is_cooldown = (failure_data[:cooldown_remaining] || 0) > 0

      render_json_response(
        status_code: is_cooldown ? 429 : 401,
        message: auth_message(MessageService::Auth::SIGN_IN_FAILED),
        error: is_cooldown ?
          auth_message(MessageService::Auth::TOO_MANY_ATTEMPTS) :
          auth_message(MessageService::Auth::INVALID_CREDENTIALS),
        meta: {
          remaining_attempts: failure_data[:remaining_attempts],
          cooldown_remaining: failure_data[:cooldown_remaining] || 0
        }
      )
    end
  end

  # POST /signin/token
  def token_sign_in
    token = token_params[:token]
    user = begin
      Warden::JWTAuth::UserDecoder.new.call(token, :user, nil)
    rescue StandardError => e
      Rails.logger.warn("#{LOG_PREFIX} Token sign in decode failed: #{e.message}")
      nil
    end

    if user.nil?
      discarded_user = User.with_discarded.discarded.find_by(jti: token)
      return if reject_discarded_account!(discarded_user)
    end

    if user
      return if reject_discarded_account!(user)

      sign_in(user)
      token = AppConfig::JWT_TOKEN.call(user)
      signup_active_session!(user: user, token: token)

      render_json_response(
        status_code: 200,
        message: auth_message(MessageService::Auth::SIGNED_IN),
        data: UserSerializer.record(user),
        meta: {
          token: token
        }
      )
    else
      render_json_response(
        status_code: 401,
        message: auth_message(MessageService::Auth::INVALID_TOKEN),
        error: auth_message(MessageService::Auth::INVALID_TOKEN)
      )
    end
  end

  # POST /signin/google
  def google_sign_in
    token = token_params[:token]
    user_info = GoogleAuthService.fetch_user_info(token)

    if !user_info || user_info["email"].blank?
      render_json_response(
        status_code: 401,
        message: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED),
        error: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED)
      )
      return
    end

    google_email = user_info["email"].to_s.strip.downcase
    user = User.with_discarded.find_by(email: google_email)

    if user
      return if reject_discarded_account!(user)

      if user.confirmed?
        save_google_profile_picture_if_missing(user, user_info["picture"])

        token = AppConfig::JWT_TOKEN.call(user)
        signup_active_session!(user: user, token: token)
        NotificationService::Center.sign_in_alert(user)

        # Existing confirmed user - just return user + token
        render_json_response(
          status_code: 200,
          message: auth_message(MessageService::Auth::SIGNED_IN),
          data: UserSerializer.record(user),
          meta: {
            token: token
          }
        )
        return
      end
    end

    # New user or unconfirmed user - return challenge token
    challenge_token = SecureRandom.urlsafe_base64(32)

    challenge_payload = {
      email: google_email,
      name: sanitize_google_name(user_info["name"] || user&.name, google_email),
      picture: user_info["picture"]
    }

    store_google_challenge!(challenge_token, challenge_payload)

    render_json_response(
      status_code: 200,
      message: auth_message(MessageService::Auth::SET_PASSWORD),
      meta: {
        password_required: true,
        challenge_token: challenge_token
      }
    )
  end

  # POST /signin/google/complete
  def google_sign_in_complete
    challenge_token = google_complete_params[:challenge_token]
    password = google_complete_params[:password].presence

    if challenge_token.blank? || password.blank?
      render_json_response(
        status_code: 422,
        message: auth_message(MessageService::Auth::SIGN_IN_FAILED),
        error: auth_message(MessageService::Auth::CHALLENGE_AND_PASSWORD_REQUIRED)
      )
      return
    end

    challenge_data = fetch_google_challenge(challenge_token)
    if challenge_data.blank?
      render_json_response(
        status_code: 401,
        message: auth_message(MessageService::Auth::INVALID_TOKEN),
        error: auth_message(MessageService::Auth::INVALID_TOKEN)
      )
      return
    end

    challenge_email = challenge_data["email"].to_s.strip.downcase
    challenge_name = sanitize_google_name(challenge_data["name"], challenge_email)
    user = User.with_discarded.find_or_initialize_by(email: challenge_email)
    return if reject_discarded_account!(user)

    sanitized_username = sanitize_email(challenge_email)

    if user.persisted?
      # User exists but was unconfirmed - update credentials, provider, and confirm
      user.assign_attributes(
        username: user.username.presence || sanitized_username,
        name: challenge_name.presence || user.name,
        password: password,
        password_confirmation: password,
        provider: AuthConstants::Provider::GOOGLE,
        confirmed_at: user.confirmed_at || Time.current
      )

      if user.save
        save_google_profile_picture_if_missing(user, challenge_data["picture"])

        clear_google_challenge!(challenge_token)

        token = AppConfig::JWT_TOKEN.call(user)
        signup_active_session!(user: user, token: token)

        NotificationService::Center.welcome(user)

        render_json_response(
          status_code: 200,
          message: auth_message(MessageService::Auth::ACCOUNT_CREATED_AND_SIGNED_IN),
          data: UserSerializer.record(user),
          meta: {
            token: token
          }
        )
      else
        render_json_response(
          status_code: 422,
          message: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED),
          error: user.errors.full_messages.uniq.to_sentence
        )
      end
      return
    end

    # New user - create them
    user.assign_attributes(
      username: sanitized_username,
      name: challenge_name,
      password: password,
      password_confirmation: password,
      provider: AuthConstants::Provider::GOOGLE,
      confirmed_at: user.confirmed_at || Time.current
    )


    created_user = true

    begin
      user_saved = user.save
    rescue ActiveRecord::RecordNotUnique
      created_user = false
      user = User.with_discarded.find_by(email: challenge_email)

      unless user
        render_json_response(
          status_code: 422,
          message: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED),
          error: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED)
        )
        return
      end

      return if reject_discarded_account!(user)

      user.assign_attributes(
        username: user.username.presence || sanitized_username,
        name: challenge_name.presence || user.name,
        password: password,
        password_confirmation: password,
        provider: AuthConstants::Provider::GOOGLE,
        confirmed_at: user.confirmed_at || Time.current
      )
      user_saved = user.save
    end

    if user_saved
      save_google_profile_picture_if_missing(user, challenge_data["picture"])

      clear_google_challenge!(challenge_token)

      token = AppConfig::JWT_TOKEN.call(user)
      signup_active_session!(user: user, token: token)

      if created_user
        NotificationService::Center.welcome(user)
      end

      render_json_response(
        status_code: created_user ? 201 : 200,
        message: auth_message(MessageService::Auth::ACCOUNT_CREATED_AND_SIGNED_IN),
        data: UserSerializer.record(user),
        meta: {
          token: token
        }
      )
    else
      render_json_response(
        status_code: 422,
        message: auth_message(MessageService::Auth::GOOGLE_AUTH_FAILED),
        error: user.errors.full_messages.uniq.to_sentence
      )
    end
  end

  def respond_with(resource, _opts = {})
    return if resource.persisted? && reject_discarded_account!(resource)

    if resource.persisted?
      token = AppConfig::JWT_TOKEN.call(resource)
      signup_active_session!(user: resource, token: token)

      render_json_response(
        status_code: 200,
        message: auth_message(MessageService::Auth::SIGNED_IN),
        data: UserSerializer.record(resource),
        meta: {
          token: token
        }
      )
    else
      render_json_response(
        status_code: 422,
        message: auth_message(MessageService::Auth::SIGN_IN_FAILED),
        error: resource.errors.full_messages.uniq.to_sentence
      )
    end
  end

  def destroy
    @user_before_sign_out = current_user
    super
  end

  # Devise normally checks whether the user is already signed out
  # before destroying the session. For this JWT API, logout is handled
  # explicitly by destroy/respond_to_on_destroy, so skip that check.
  def verify_signed_out_user(*_args); end

  def respond_to_on_destroy(*_args)
    if @user_before_sign_out
      clear_active_session!(@user_before_sign_out)

      render_json_response(
        status_code: 200,
        message: auth_message(MessageService::Auth::SIGNED_OUT)
      )
    else
      render_json_response(
        status_code: 401,
        message: auth_message(MessageService::Auth::SIGN_OUT_FAILED),
        error: auth_message(MessageService::Auth::ACTIVE_SESSION_NOT_FOUND)
      )
    end
  end

  private

  def auth_message(key, **options)
    MessageService::Auth.t(key, **options)
  end

  def reject_discarded_account!(user)
    return false unless user&.discarded?

    render_json_response(
      status_code: 403,
      message: auth_message(MessageService::Auth::ACCOUNT_DISCARDED),
      error: auth_message(MessageService::Auth::ACCOUNT_DISCARDED)
    )
    true
  end

  def sanitize_google_name(raw_name, email)
    cleaned = raw_name.to_s.gsub(/[<>:;?]/, "").squish.first(50)
    return cleaned if cleaned.present?

    fallback = email.to_s.split("@").first.to_s.gsub(/[^a-zA-Z0-9]+/, " ").squish.titleize.first(50)
    fallback.presence || "User"
  end

  # Helper method to sanitize email addresses from Google sign-in
  def sanitize_email(email)
    local_part = email.to_s.split("@").first.to_s.downcase
    sanitized_username = local_part.gsub(/[^a-z0-9_]/, "_").squeeze("_").gsub(/\A_+|_+\z/, "").first(30)
    sanitized_username = "user_#{sanitized_username}" if sanitized_username.length < 3
    sanitized_username = sanitized_username.first(30)

    return sanitized_username unless User.with_discarded.where("LOWER(username) = ?", sanitized_username).exists?

    base = sanitized_username.first(23)
    base = "user" if base.blank?
    5.times do
      candidate = "#{base}_#{format('%06d', SecureRandom.random_number(10**6))}"
      return candidate unless User.with_discarded.where("LOWER(username) = ?", candidate).exists?
    end
    "#{base}_#{SecureRandom.hex(3)}"
  end

  def save_google_profile_picture_if_missing(user, picture_url)
    return if picture_url.blank?
    return if user.assets.where(type: AssetConstants::AssetType::AVATAR).where.not(storage_key: nil).exists?

    asset = user.assets.find_or_initialize_by(type: AssetConstants::AssetType::AVATAR)
    storage_key = AssetConstants::AssetName.google_profile(user.id)
    asset.assign_attributes(
      name: storage_key,
      url: picture_url,
      type: AssetConstants::AssetType::AVATAR,
      format: AssetConstants::AssetFormat::IMAGE,
      source: AssetConstants::AssetSource::GOOGLE,
      assetable: user,
      status: MediaConstants::Status::PENDING
    )

    if asset.save
      old_avatars = user.assets.where(type: AssetConstants::AssetType::AVATAR).where.not(id: asset.id)
      Asset.purge_and_destroy_all!(old_avatars)
      user.assets.reset
      Media::ImportRemoteImageJob.perform_later(asset_id: asset.id, source_url: picture_url, storage_key: storage_key)
      return
    end

    Rails.logger.warn(
      "#{LOG_PREFIX} Failed to save Google profile picture " \
      "for user #{user.id}: #{asset.errors.full_messages}"
    )
  rescue StandardError => e
    Rails.logger.warn(
      "#{LOG_PREFIX} Unexpected error saving Google profile picture " \
      "for user #{user.id}: #{e.message}"
    )
  end

  def session_key_for(user_id, platform = platform_session)
    AuthConstants::Session.key(user_id, platform)
  end

  def signup_active_session!(user:, token:)
    ttl = SettingService.get(SettingConstants::Keys::AUTH_SESSION_TIMEOUT_SECONDS).to_i.seconds
    CacheService.write(session_key_for(user.id), token, expires_in: ttl)
  rescue => e
    Rails.logger.error("#{LOG_PREFIX} Failed to sign up active session: #{e.message}")
  end

  def clear_active_session!(user)
    token = request.headers[AuthConstants::Headers::AUTHORIZATION].to_s.split(" ").last
    key = session_key_for(user.id)
    active_token = CacheService.read(key)

    return if active_token.blank?

    if token.present? && active_token == token
      CacheService.delete(key)
    end
  rescue => e
    Rails.logger.error("#{LOG_PREFIX} Failed to clear active session: #{e.message}")
  end


  def google_challenge_key(challenge_token)
    "google_signin:challenge:#{challenge_token}"
  end

  def store_google_challenge!(challenge_token, payload)
    CacheService.write(google_challenge_key(challenge_token), payload.to_json, expires_in: 5.minutes)
  rescue => e
    Rails.logger.error("#{LOG_PREFIX} Failed to store Google challenge: #{e.message}")
  end

  def fetch_google_challenge(challenge_token)
    raw_payload = CacheService.read(google_challenge_key(challenge_token))
    return nil if raw_payload.blank?

    JSON.parse(raw_payload)
  rescue JSON::ParserError => e
    Rails.logger.error("#{LOG_PREFIX} Invalid Google challenge payload: #{e.message}")
    nil
  end

  def clear_google_challenge!(challenge_token)
    CacheService.delete(google_challenge_key(challenge_token))
  rescue => e
    Rails.logger.error("#{LOG_PREFIX} Failed to clear Google challenge: #{e.message}")
  end

  def sign_in_params
    params.require(:user).permit(:signin_key, :password)
  end

  def peek_params
    params.permit(:email)
  end

  def token_params
    params.permit(:token)
  end

  def google_complete_params
    params.permit(:challenge_token, :password)
  end
end
