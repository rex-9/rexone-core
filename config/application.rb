require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative "app_config"

module RexOneCore
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.

    config.time_zone = AppConfig::SERVER_TIMEZONE
    config.active_record.default_timezone = :utc

    # Media variants are handled by the custom Garage/Vips pipeline.
    config.active_storage.variant_processor = :disabled

    # The legacy SassC-based CSS compressor cannot parse modern media range
    # syntax (e.g. `@media (width >= 40rem)` used by solid_web_ui/rails_pulse),
    # which aborts asset compilation. Modern CSS passes through untouched.
    config.assets.css_compressor = nil

    # Admin API translations are grouped by resource under locales/admin.
    config.i18n.load_path += Dir[Rails.root.join("config/locales/admin/**/*.{rb,yml}")]
    config.i18n.available_locales = %i[en my]
    config.i18n.default_locale = :en
    config.i18n.fallbacks = [ :en ]

    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    Rails.application.config.secret_key_base = AppConfig::SECRET_KEY_BASE.presence || Rails.application.credentials.secret_key_base unless AppConfig::SECRET_KEY_BASE_DUMMY

    # Enable Flash, Cookies, MethodOverride for Administrate Gem
    config.middleware.use ActionDispatch::Flash
    config.session_store :cookie_store
    config.middleware.use ActionDispatch::Cookies
    config.middleware.use ActionDispatch::Session::CookieStore, config.session_options
    config.middleware.use ::Rack::MethodOverride

    # ---- Solid Stack ----
    # Use Solid Queue as the default Active Job adapter
    config.active_job.queue_adapter = :solid_queue

    # Use Solid Cache as the default cache store
    config.cache_store = :solid_cache_store

    # Enable fiber isolation if you plan to use fibers in jobs (recommended)
    # This allows Active Support to maintain per-fiber state
    config.active_support.isolation_level = :fiber

    # Optional: If you use multiple databases, you can specify a separate
    # database for Solid Cache and Solid Queue, but for simplicity we use
    # the primary one.
  end
end
