require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Ensures that a master key has been made available in ENV["RAILS_MASTER_KEY"], config/master.key, or an environment
  # key such as config/master.key. This key is used to decrypt credentials (and other encrypted files).
  config.require_master_key = !AppConfig::SECRET_KEY_BASE_DUMMY

  # Disable serving static files from `public/`, relying on NGINX/Apache to do so instead.
  # config.public_file_server.enabled = false # Default False

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Specifies the header that your server uses for sending files.
  # config.action_dispatch.x_sendfile_header = "X-Sendfile" # for Apache
  # config.action_dispatch.x_sendfile_header = "X-Accel-Redirect" # for NGINX

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Mount Action Cable outside main process or domain.
  # config.action_cable.mount_path = nil
  # config.action_cable.url = "wss://example.com/cable"
  # Action Cable allowed origins in production (Secure: NO localhost in production by default)
  cable_origins = []

  if AppConfig::PRODUCT_DOMAIN.present?
    p_domain = AppConfig::PRODUCT_DOMAIN
    cable_origins << %r{\Ahttps?://([a-zA-Z0-9-]+\.)*#{Regexp.escape(p_domain)}(:\d+)?\z}
  end

  cable_origins << AppConfig::CLIENT_BASE_URL if AppConfig::CLIENT_BASE_URL.present?
  if AppConfig::CORS_ORIGINS.any?
    cable_origins.concat(AppConfig::CORS_ORIGINS)
  end

  if AppConfig::CORS_ALLOW_LOCALHOST
    cable_origins << %r{\Ahttp://localhost(:\d+)?\z}
    cable_origins << %r{\Ahttp://127\.0\.0\.1(:\d+)?\z}
  end

  config.action_cable.allowed_request_origins = cable_origins.compact
  # Native mobile clients connect without a browser Origin header and are authenticated via JWT.
  config.action_cable.disable_request_forgery_protection = true

  # Assume all access to the app is happening through a SSL-terminating reverse proxy (Traefik/Coolify).
  # Can be used together with config.force_ssl for Strict-Transport-Security and secure cookies.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint so Docker healthcheck succeeds.
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)
  config.solid_queue.logger = config.logger

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = AppConfig::RAILS_LOG_LEVEL

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  # Cache store
  config.cache_store = :solid_cache_store

  # Use Solid Queue for production job processing
  config.active_job.queue_adapter = :solid_queue
  # config.solid_queue.connects_to = { database: { writing: :queue } } # Separate DB

  # Allow in-progress jobs time to finish during deployment/restart.
  config.solid_queue.shutdown_timeout = AppConfig::SOLID_QUEUE_SHUTDOWN_TIMEOUT

  # Set queue name prefix for production (Optional for single app)
  # config.active_job.queue_name_prefix = "rexone_core_production"

  # Use a custom queue name delimiter (Optional for single app)
  # config.active_job.queue_name_delimiter = "_"

  # Disable caching for Action Mailer templates even if Action Controller caching is enabled.
  # config.action_mailer.perform_caching = false

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  config.action_mailer.raise_delivery_errors = true

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: AppConfig::RAILS_SERVER_HOST, protocol: "https" }

  # Specify outgoing SMTP server. Remember to add smtp/* credentials via bin/rails credentials:edit.
  # config.action_mailer.smtp_settings = {
  #   user_name: Rails.application.credentials.dig(:smtp, :user_name),
  #   password: Rails.application.credentials.dig(:smtp, :password),
  #   address: "smtp.example.com",
  #   port: 587,
  #   authentication: :plain
  # }

  # SMTP settings
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.smtp_settings = {
    address:              AppConfig::SMTP_ADDRESS,
    port:                 AppConfig::SMTP_PORT,
    domain:               AppConfig::SMTP_DOMAIN,
    user_name:            AppConfig::SMTP_USERNAME,
    password:             AppConfig::SMTP_PASSWORD,
    authentication:       "plain",
    enable_starttls_auto: true
  }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  allowed_hosts = []

  if AppConfig::PRODUCT_DOMAIN.present?
    p_domain = AppConfig::PRODUCT_DOMAIN
    allowed_hosts << p_domain
    allowed_hosts << /.+\.#{Regexp.escape(p_domain)}/
  end

  if AppConfig::SERVER_BASE_URL.present?
    begin
      server_host = URI.parse(AppConfig::SERVER_BASE_URL).host
      allowed_hosts << server_host if server_host.present?
    rescue URI::InvalidURIError
    end
  end

  if AppConfig::CLIENT_BASE_URL.present?
    begin
      client_host = URI.parse(AppConfig::CLIENT_BASE_URL).host
      allowed_hosts << client_host if client_host.present?
    rescue URI::InvalidURIError
    end
  end

  if AppConfig::RAILS_SERVER_HOST.present? && AppConfig::RAILS_SERVER_HOST != "localhost"
    allowed_hosts << AppConfig::RAILS_SERVER_HOST
  end

  AppConfig::CORS_ORIGINS.each do |origin|
    begin
      origin_host = URI.parse(origin).host
      allowed_hosts << origin_host if origin_host.present?
    rescue URI::InvalidURIError
    end
  end

  # Allow localhost in production only if explicitly opted in
  if AppConfig::CORS_ALLOW_LOCALHOST
    allowed_hosts << /localhost(:\d+)?/
    allowed_hosts << /127\.0\.0\.1(:\d+)?/
  end

  if allowed_hosts.any?
    config.hosts = allowed_hosts.uniq
  else
    config.hosts.clear
  end

  # Skip DNS rebinding protection for the default health check endpoint.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
