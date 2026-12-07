# frozen_string_literal: true

# app/constants/setting_constants.rb
module SettingConstants
  module Category
    GENERAL      = "general".freeze
    AUTH         = "auth".freeze
    EMAIL        = "email".freeze
    NOTIFICATION = "notification".freeze
    PAYMENT      = "payment".freeze
    AI           = "ai".freeze
    SPEECH       = "speech".freeze
    STORAGE      = "storage".freeze
    MEDIA        = "media".freeze

    ALL = [
      GENERAL,
      AUTH,
      EMAIL,
      NOTIFICATION,
      PAYMENT,
      AI,
      SPEECH,
      STORAGE,
      MEDIA
    ].freeze
  end

  module ValueType
    STRING  = "string".freeze
    INTEGER = "integer".freeze
    DECIMAL = "decimal".freeze
    BOOLEAN = "boolean".freeze
    URL     = "url".freeze

    ALL = [ STRING, INTEGER, DECIMAL, BOOLEAN, URL ].freeze
  end

  module Keys
    # General / Store links
    STORE_IOS_URL     = "store.ios_url".freeze
    STORE_ANDROID_URL = "store.android_url".freeze

    # Auth
    AUTH_SESSION_TIMEOUT_SECONDS    = "auth.session_timeout_seconds".freeze
    AUTH_CONFIRM_CODE_WITHIN_SECONDS = "auth.confirm_code_within_seconds".freeze

    # Email
    EMAIL_PROVIDER       = "email.provider".freeze
    EMAIL_FROM_ADDRESS   = "email.from_address".freeze
    EMAIL_BREVO_BASE_URL = "email.brevo_base_url".freeze

    # Notification
    NOTIFICATION_ONE_SIGNAL_DEFAULT_SOUND = "notification.one_signal_default_sound".freeze
    NOTIFICATION_READ_RETENTION_DAYS      = "notification.read_retention_days".freeze
    NOTIFICATION_UNREAD_RETENTION_DAYS    = "notification.unread_retention_days".freeze
    NOTIFICATION_DISCARDED_RETENTION_DAYS = "notification.discarded_retention_days".freeze

    # Payment
    PAYMENT_STRIPE_SUCCESS_URL = "payment.stripe_success_url".freeze
    PAYMENT_STRIPE_CANCEL_URL  = "payment.stripe_cancel_url".freeze
    PAYMENT_BATCH_COUPON_LIMIT = "payment.batch_coupon_limit".freeze

    # AI
    AI_DEFAULT_PROVIDER    = "ai.default_provider".freeze
    AI_PRICING_REGISTRY_URL = "ai.pricing_registry_url".freeze
    AI_DEEPSEEK_BASE_URL   = "ai.deepseek_base_url".freeze
    AI_DEEPSEEK_MODEL      = "ai.deepseek_model".freeze
    AI_GEMINI_BASE_URL     = "ai.gemini_base_url".freeze
    AI_GEMINI_MODEL        = "ai.gemini_model".freeze
    AI_OPENAI_BASE_URL     = "ai.openai_base_url".freeze
    AI_OPENAI_MODEL        = "ai.openai_model".freeze
    AI_ANTHROPIC_BASE_URL  = "ai.anthropic_base_url".freeze
    AI_ANTHROPIC_MODEL     = "ai.anthropic_model".freeze

    # Speech
    SPEECH_SERVICE_BASE_URL  = "speech.service_base_url".freeze
    SPEECH_TTS_ENDPOINT_PATH = "speech.tts_endpoint_path".freeze
    SPEECH_STT_ENDPOINT_PATH = "speech.stt_endpoint_path".freeze
    SPEECH_AZURE_REGION      = "speech.azure_region".freeze
    SPEECH_AZURE_LANGUAGE    = "speech.azure_language".freeze
    SPEECH_AZURE_VOICE       = "speech.azure_voice".freeze

    # Storage
    STORAGE_PROVIDER           = "storage.provider".freeze
    STORAGE_S3_BUCKET          = "storage.s3_bucket".freeze
    STORAGE_S3_ENDPOINT        = "storage.s3_endpoint".freeze
    STORAGE_S3_PUBLIC_ENDPOINT = "storage.s3_public_endpoint".freeze
    STORAGE_S3_REGION          = "storage.s3_region".freeze
    STORAGE_S3_FOLDER_PREFIX   = "storage.s3_folder_prefix".freeze
    STORAGE_S3_ADMIN_ENDPOINT  = "storage.s3_admin_endpoint".freeze

    # Media
    MEDIA_MAX_VIDEO_SIZE_MB      = "media.max_video_size_mb".freeze
    MEDIA_MAX_AUDIO_SIZE_MB      = "media.max_audio_size_mb".freeze
    MEDIA_MAX_IMAGE_SIZE_MB      = "media.max_image_size_mb".freeze
    MEDIA_MAX_OTHER_SIZE_MB      = "media.max_other_size_mb".freeze
    MEDIA_VIDEO_CRF              = "media.video_crf".freeze
    MEDIA_VIDEO_PRESET           = "media.video_preset".freeze
    MEDIA_VIDEO_MAX_WIDTH        = "media.video_max_width".freeze
    MEDIA_VIDEO_MAX_HEIGHT       = "media.video_max_height".freeze
    MEDIA_VIDEO_MAX_BITRATE      = "media.video_max_bitrate".freeze
    MEDIA_VIDEO_BUFFER_SIZE      = "media.video_buffer_size".freeze
    MEDIA_VIDEO_AUDIO_BITRATE    = "media.video_audio_bitrate".freeze
    MEDIA_VIDEO_CODEC            = "media.video_codec".freeze
    MEDIA_VIDEO_AUDIO_CODEC      = "media.video_audio_codec".freeze
    MEDIA_AUDIO_BITRATE          = "media.audio_bitrate".freeze
    MEDIA_AUDIO_CODEC            = "media.audio_codec".freeze
    MEDIA_IMAGE_JPEG_QUALITY     = "media.image_jpeg_quality".freeze
    MEDIA_IMAGE_PNG_QUALITY      = "media.image_png_quality".freeze
    MEDIA_IMAGE_PNG_COMPRESSION  = "media.image_png_compression".freeze
    MEDIA_IMAGE_WEBP_QUALITY     = "media.image_webp_quality".freeze
    MEDIA_IMAGE_MAX_WIDTH        = "media.image_max_width".freeze
    MEDIA_IMAGE_MAX_HEIGHT       = "media.image_max_height".freeze
    MEDIA_MAX_COMPRESSION_PASSES = "media.max_compression_passes".freeze
    MEDIA_PLAYBACK_URL_TTL_SECONDS = "media.playback_url_ttl_seconds".freeze
  end

  FFMPEG_PRESETS = %w[ultrafast superfast veryfast faster fast medium slow slower veryslow].freeze

  REGISTRY = [
    # General (2)
    {
      key: Keys::STORE_IOS_URL,
      category: Category::GENERAL,
      label: "Apple App Store URL",
      description: "Public Apple App Store listing link used in landing badges and forced-update responses.",
      value_type: ValueType::URL,
      default_value: "",
      is_public: true
    },
    {
      key: Keys::STORE_ANDROID_URL,
      category: Category::GENERAL,
      label: "Google Play Store URL",
      description: "Public Google Play Store listing link used in landing badges and forced-update responses.",
      value_type: ValueType::URL,
      default_value: "",
      is_public: true
    },

    # Auth (2)
    {
      key: Keys::AUTH_SESSION_TIMEOUT_SECONDS,
      category: Category::AUTH,
      label: "Session Timeout (seconds)",
      description: "Sliding expiration window in seconds for active platform sessions in cache (default 7 days).",
      value_type: ValueType::INTEGER,
      default_value: "604800"
    },
    {
      key: Keys::AUTH_CONFIRM_CODE_WITHIN_SECONDS,
      category: Category::AUTH,
      label: "Confirmation Code Window (seconds)",
      description: "How long a 6-digit email verification code remains valid before expiring.",
      value_type: ValueType::INTEGER,
      default_value: "600"
    },

    # Email (3)
    {
      key: Keys::EMAIL_PROVIDER,
      category: Category::EMAIL,
      label: "Email Provider",
      description: "Active transactional email delivery provider used for OTPs, receipts, and alerts.",
      value_type: ValueType::STRING,
      default_value: "one_signal",
      allowed_values: %w[one_signal brevo]
    },
    {
      key: Keys::EMAIL_FROM_ADDRESS,
      category: Category::EMAIL,
      label: "Sender Email Address",
      description: "Default From address displayed on outgoing transactional emails.",
      value_type: ValueType::STRING,
      default_value: "support@rexone.com"
    },
    {
      key: Keys::EMAIL_BREVO_BASE_URL,
      category: Category::EMAIL,
      label: "Brevo API Base URL",
      description: "REST endpoint base URL for the Brevo transactional email provider.",
      value_type: ValueType::URL,
      default_value: "https://api.brevo.com/v3"
    },

    # Notification (4)
    {
      key: Keys::NOTIFICATION_ONE_SIGNAL_DEFAULT_SOUND,
      category: Category::NOTIFICATION,
      label: "OneSignal Default Push Sound",
      description: "Sound resource name played for incoming OneSignal push notifications.",
      value_type: ValueType::STRING,
      default_value: "default"
    },
    {
      key: Keys::NOTIFICATION_READ_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Read Notification Retention (days)",
      description: "Days before read in-app notifications are cleaned up by the background job.",
      value_type: ValueType::INTEGER,
      default_value: "30"
    },
    {
      key: Keys::NOTIFICATION_UNREAD_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Unread Notification Retention (days)",
      description: "Days before unread in-app notifications are cleaned up by the background job.",
      value_type: ValueType::INTEGER,
      default_value: "90"
    },
    {
      key: Keys::NOTIFICATION_DISCARDED_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Discarded Notification Retention (days)",
      description: "Days before soft-deleted notifications are permanently purged.",
      value_type: ValueType::INTEGER,
      default_value: "7"
    },

    # Payment (3)
    {
      key: Keys::PAYMENT_STRIPE_SUCCESS_URL,
      category: Category::PAYMENT,
      label: "Stripe Checkout Success URL",
      description: "Default redirect URL when a Stripe checkout session completes successfully.",
      value_type: ValueType::URL,
      default_value: "http://localhost:4000/success"
    },
    {
      key: Keys::PAYMENT_STRIPE_CANCEL_URL,
      category: Category::PAYMENT,
      label: "Stripe Checkout Cancel URL",
      description: "Default redirect URL when a user cancels a Stripe checkout session.",
      value_type: ValueType::URL,
      default_value: "http://localhost:4000/cancel"
    },
    {
      key: Keys::PAYMENT_BATCH_COUPON_LIMIT,
      category: Category::PAYMENT,
      label: "Batch Coupon Generation Limit",
      description: "Maximum number of coupons allowed in a single batch creation request.",
      value_type: ValueType::INTEGER,
      default_value: "100"
    },

    # AI (10)
    {
      key: Keys::AI_DEFAULT_PROVIDER,
      category: Category::AI,
      label: "Default AI Provider",
      description: "Default AI provider selected when creating profiles or resolving fallback inference.",
      value_type: ValueType::STRING,
      default_value: "deepseek",
      allowed_values: %w[deepseek gemini openai anthropic]
    },
    {
      key: Keys::AI_PRICING_REGISTRY_URL,
      category: Category::AI,
      label: "AI Pricing Registry URL",
      description: "Remote JSON registry URL fetched when syncing token costs per AI model.",
      value_type: ValueType::URL,
      default_value: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json"
    },
    {
      key: Keys::AI_DEEPSEEK_BASE_URL,
      category: Category::AI,
      label: "DeepSeek Base URL",
      description: "API endpoint base URL for DeepSeek completions.",
      value_type: ValueType::URL,
      default_value: "https://api.deepseek.com"
    },
    {
      key: Keys::AI_DEEPSEEK_MODEL,
      category: Category::AI,
      label: "DeepSeek Default Model",
      description: "Default DeepSeek model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "deepseek-chat"
    },
    {
      key: Keys::AI_GEMINI_BASE_URL,
      category: Category::AI,
      label: "Google Gemini Base URL",
      description: "OpenAI-compatible endpoint base URL for Google Gemini completions.",
      value_type: ValueType::URL,
      default_value: "https://generativelanguage.googleapis.com/v1beta/openai"
    },
    {
      key: Keys::AI_GEMINI_MODEL,
      category: Category::AI,
      label: "Google Gemini Default Model",
      description: "Default Gemini model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "gemini-2.5-flash"
    },
    {
      key: Keys::AI_OPENAI_BASE_URL,
      category: Category::AI,
      label: "OpenAI Base URL",
      description: "API endpoint base URL for OpenAI completions.",
      value_type: ValueType::URL,
      default_value: "https://api.openai.com/v1"
    },
    {
      key: Keys::AI_OPENAI_MODEL,
      category: Category::AI,
      label: "OpenAI Default Model",
      description: "Default OpenAI model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "gpt-4o-mini"
    },
    {
      key: Keys::AI_ANTHROPIC_BASE_URL,
      category: Category::AI,
      label: "Anthropic Base URL",
      description: "API endpoint base URL for Anthropic Claude completions.",
      value_type: ValueType::URL,
      default_value: "https://api.anthropic.com/v1"
    },
    {
      key: Keys::AI_ANTHROPIC_MODEL,
      category: Category::AI,
      label: "Anthropic Default Model",
      description: "Default Anthropic model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "claude-3-5-sonnet-latest"
    },

    # Speech (6)
    {
      key: Keys::SPEECH_SERVICE_BASE_URL,
      category: Category::SPEECH,
      label: "Nova Speech Service Base URL",
      description: "Base URL for custom self-hosted TTS/STT speech HTTP microservice.",
      value_type: ValueType::URL,
      default_value: ""
    },
    {
      key: Keys::SPEECH_TTS_ENDPOINT_PATH,
      category: Category::SPEECH,
      label: "Nova TTS Endpoint Path",
      description: "Relative path on the speech microservice for text-to-speech requests.",
      value_type: ValueType::STRING,
      default_value: "/ssml-to-speech"
    },
    {
      key: Keys::SPEECH_STT_ENDPOINT_PATH,
      category: Category::SPEECH,
      label: "Nova STT Endpoint Path",
      description: "Relative path on the speech microservice for speech-to-text requests.",
      value_type: ValueType::STRING,
      default_value: "/speech-to-text"
    },
    {
      key: Keys::SPEECH_AZURE_REGION,
      category: Category::SPEECH,
      label: "Azure Speech Region",
      description: "Azure Cognitive Services region identifier (e.g. southeastasia).",
      value_type: ValueType::STRING,
      default_value: "southeastasia"
    },
    {
      key: Keys::SPEECH_AZURE_LANGUAGE,
      category: Category::SPEECH,
      label: "Azure Speech Language",
      description: "Default BCP-47 speech recognition & synthesis locale (e.g. en-US).",
      value_type: ValueType::STRING,
      default_value: "en-US"
    },
    {
      key: Keys::SPEECH_AZURE_VOICE,
      category: Category::SPEECH,
      label: "Azure Speech Voice",
      description: "Default Azure Neural TTS voice identifier.",
      value_type: ValueType::STRING,
      default_value: "en-US-AvaNeural"
    },

    # Storage (7)
    {
      key: Keys::STORAGE_PROVIDER,
      category: Category::STORAGE,
      label: "Active Storage Provider",
      description: "Primary object storage backend used for media uploads and playback URLs.",
      value_type: ValueType::STRING,
      default_value: "garage",
      allowed_values: %w[garage cloudinary local]
    },
    {
      key: Keys::STORAGE_S3_BUCKET,
      category: Category::STORAGE,
      label: "S3 / Garage Bucket Name",
      description: "Bucket name used for S3-compatible Garage object storage.",
      value_type: ValueType::STRING,
      default_value: "rexone"
    },
    {
      key: Keys::STORAGE_S3_ENDPOINT,
      category: Category::STORAGE,
      label: "S3 Internal Endpoint",
      description: "Internal S3-compatible API endpoint reachable by Rails and workers.",
      value_type: ValueType::URL,
      default_value: "http://garage:3100"
    },
    {
      key: Keys::STORAGE_S3_PUBLIC_ENDPOINT,
      category: Category::STORAGE,
      label: "S3 Public Endpoint",
      description: "Public base URL rewritten into presigned media URLs for web/mobile clients.",
      value_type: ValueType::URL,
      default_value: "http://localhost:3100"
    },
    {
      key: Keys::STORAGE_S3_REGION,
      category: Category::STORAGE,
      label: "S3 Region",
      description: "Region string signed in S3 / Garage requests.",
      value_type: ValueType::STRING,
      default_value: "garage"
    },
    {
      key: Keys::STORAGE_S3_FOLDER_PREFIX,
      category: Category::STORAGE,
      label: "S3 Object Key Prefix",
      description: "Optional environment folder prefix prepended to uploaded storage keys.",
      value_type: ValueType::STRING,
      default_value: "dev"
    },
    {
      key: Keys::STORAGE_S3_ADMIN_ENDPOINT,
      category: Category::STORAGE,
      label: "Garage Admin API Endpoint",
      description: "Internal Garage admin endpoint used for bucket storage telemetry.",
      value_type: ValueType::URL,
      default_value: "http://garage:3101"
    },

    # Media (23)
    {
      key: Keys::MEDIA_MAX_VIDEO_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Video Upload Size (MB)",
      description: "Maximum allowed video file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "300"
    },
    {
      key: Keys::MEDIA_MAX_AUDIO_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Audio Upload Size (MB)",
      description: "Maximum allowed audio file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "100"
    },
    {
      key: Keys::MEDIA_MAX_IMAGE_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Image Upload Size (MB)",
      description: "Maximum allowed image file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "10"
    },
    {
      key: Keys::MEDIA_MAX_OTHER_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Other File Upload Size (MB)",
      description: "Maximum allowed size in megabytes for non-media document/archive uploads.",
      value_type: ValueType::INTEGER,
      default_value: "30"
    },
    {
      key: Keys::MEDIA_VIDEO_CRF,
      category: Category::MEDIA,
      label: "Video Compression CRF",
      description: "FFmpeg Constant Rate Factor (0–51, lower means higher visual quality).",
      value_type: ValueType::INTEGER,
      default_value: "23"
    },
    {
      key: Keys::MEDIA_VIDEO_PRESET,
      category: Category::MEDIA,
      label: "Video Encoding Preset",
      description: "FFmpeg x264 speed/efficiency preset.",
      value_type: ValueType::STRING,
      default_value: "medium",
      allowed_values: FFMPEG_PRESETS
    },
    {
      key: Keys::MEDIA_VIDEO_MAX_WIDTH,
      category: Category::MEDIA,
      label: "Video Max Width (px)",
      description: "Maximum horizontal resolution when transcoding uploaded videos.",
      value_type: ValueType::INTEGER,
      default_value: "1920"
    },
    {
      key: Keys::MEDIA_VIDEO_MAX_HEIGHT,
      category: Category::MEDIA,
      label: "Video Max Height (px)",
      description: "Maximum vertical resolution when transcoding uploaded videos.",
      value_type: ValueType::INTEGER,
      default_value: "1080"
    },
    {
      key: Keys::MEDIA_VIDEO_MAX_BITRATE,
      category: Category::MEDIA,
      label: "Video Max Bitrate",
      description: "FFmpeg maximum video bitrate target (e.g. 5M).",
      value_type: ValueType::STRING,
      default_value: "5M"
    },
    {
      key: Keys::MEDIA_VIDEO_BUFFER_SIZE,
      category: Category::MEDIA,
      label: "Video VBV Buffer Size",
      description: "FFmpeg rate-control buffer size (e.g. 10M).",
      value_type: ValueType::STRING,
      default_value: "10M"
    },
    {
      key: Keys::MEDIA_VIDEO_AUDIO_BITRATE,
      category: Category::MEDIA,
      label: "Video Audio Track Bitrate",
      description: "FFmpeg audio track bitrate for transcoded videos (e.g. 128k).",
      value_type: ValueType::STRING,
      default_value: "128k"
    },
    {
      key: Keys::MEDIA_VIDEO_CODEC,
      category: Category::MEDIA,
      label: "Video Codec",
      description: "FFmpeg video encoder codec (e.g. libx264).",
      value_type: ValueType::STRING,
      default_value: "libx264"
    },
    {
      key: Keys::MEDIA_VIDEO_AUDIO_CODEC,
      category: Category::MEDIA,
      label: "Video Audio Codec",
      description: "FFmpeg audio encoder codec for video files (e.g. aac).",
      value_type: ValueType::STRING,
      default_value: "aac"
    },
    {
      key: Keys::MEDIA_AUDIO_BITRATE,
      category: Category::MEDIA,
      label: "Standalone Audio Bitrate",
      description: "FFmpeg bitrate for standalone compressed audio assets (e.g. 128k).",
      value_type: ValueType::STRING,
      default_value: "128k"
    },
    {
      key: Keys::MEDIA_AUDIO_CODEC,
      category: Category::MEDIA,
      label: "Standalone Audio Codec",
      description: "FFmpeg audio encoder codec for standalone audio uploads.",
      value_type: ValueType::STRING,
      default_value: "aac"
    },
    {
      key: Keys::MEDIA_IMAGE_JPEG_QUALITY,
      category: Category::MEDIA,
      label: "JPEG Image Quality",
      description: "libvips JPEG compression quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "82"
    },
    {
      key: Keys::MEDIA_IMAGE_PNG_QUALITY,
      category: Category::MEDIA,
      label: "PNG Image Quality",
      description: "libvips palette PNG quantization quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "82"
    },
    {
      key: Keys::MEDIA_IMAGE_PNG_COMPRESSION,
      category: Category::MEDIA,
      label: "PNG Zlib Compression Level",
      description: "libvips PNG zlib compression effort (0–9).",
      value_type: ValueType::INTEGER,
      default_value: "9"
    },
    {
      key: Keys::MEDIA_IMAGE_WEBP_QUALITY,
      category: Category::MEDIA,
      label: "WebP Image Quality",
      description: "libvips WebP compression quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "80"
    },
    {
      key: Keys::MEDIA_IMAGE_MAX_WIDTH,
      category: Category::MEDIA,
      label: "Image Max Width (px)",
      description: "Maximum image width in pixels when compressing or rasterizing SVGs.",
      value_type: ValueType::INTEGER,
      default_value: "1920"
    },
    {
      key: Keys::MEDIA_IMAGE_MAX_HEIGHT,
      category: Category::MEDIA,
      label: "Image Max Height (px)",
      description: "Maximum image height in pixels when compressing or rasterizing SVGs.",
      value_type: ValueType::INTEGER,
      default_value: "1080"
    },
    {
      key: Keys::MEDIA_MAX_COMPRESSION_PASSES,
      category: Category::MEDIA,
      label: "Max Compression Passes",
      description: "Maximum compression passes allowed per media asset before marking optimal.",
      value_type: ValueType::INTEGER,
      default_value: "2"
    },
    {
      key: Keys::MEDIA_PLAYBACK_URL_TTL_SECONDS,
      category: Category::MEDIA,
      label: "Playback URL TTL (seconds)",
      description: "Expiration lifetime in seconds for signed media playback URLs.",
      value_type: ValueType::INTEGER,
      default_value: "3600"
    }
  ].map(&:freeze).freeze

  REGISTRY_BY_KEY = REGISTRY.index_by { |entry| entry[:key] }.freeze

  INTEGRATION_REQUIREMENTS = [
    {
      key: "ai.deepseek",
      category: Category::AI,
      label: "DeepSeek",
      env_keys: %w[DEEPSEEK_API_KEY],
      setting_keys: [ Keys::AI_DEEPSEEK_BASE_URL, Keys::AI_DEEPSEEK_MODEL ]
    },
    {
      key: "ai.gemini",
      category: Category::AI,
      label: "Google Gemini",
      env_keys: %w[GEMINI_API_KEY],
      setting_keys: [ Keys::AI_GEMINI_BASE_URL, Keys::AI_GEMINI_MODEL ]
    },
    {
      key: "ai.openai",
      category: Category::AI,
      label: "OpenAI",
      env_keys: %w[OPENAI_API_KEY],
      setting_keys: [ Keys::AI_OPENAI_BASE_URL, Keys::AI_OPENAI_MODEL ]
    },
    {
      key: "ai.anthropic",
      category: Category::AI,
      label: "Anthropic",
      env_keys: %w[ANTHROPIC_API_KEY],
      setting_keys: [ Keys::AI_ANTHROPIC_BASE_URL, Keys::AI_ANTHROPIC_MODEL ]
    },
    {
      key: "email.one_signal",
      category: Category::EMAIL,
      label: "OneSignal Email",
      env_keys: %w[ONE_SIGNAL_APP_ID ONE_SIGNAL_API_KEY],
      setting_keys: [ Keys::EMAIL_PROVIDER, Keys::EMAIL_FROM_ADDRESS ]
    },
    {
      key: "email.brevo",
      category: Category::EMAIL,
      label: "Brevo",
      env_keys: %w[BREVO_API_KEY],
      setting_keys: [ Keys::EMAIL_BREVO_BASE_URL ]
    },
    {
      key: "notification.one_signal",
      category: Category::NOTIFICATION,
      label: "OneSignal Push",
      env_keys: %w[ONE_SIGNAL_APP_ID ONE_SIGNAL_API_KEY],
      setting_keys: [ Keys::NOTIFICATION_ONE_SIGNAL_DEFAULT_SOUND ]
    },
    {
      key: "payment.stripe",
      category: Category::PAYMENT,
      label: "Stripe",
      env_keys: %w[STRIPE_SECRET_KEY STRIPE_PUBLISHABLE_KEY STRIPE_WEBHOOK_SECRET],
      setting_keys: [ Keys::PAYMENT_STRIPE_SUCCESS_URL, Keys::PAYMENT_STRIPE_CANCEL_URL ]
    },
    {
      key: "speech.azure",
      category: Category::SPEECH,
      label: "Azure Speech",
      env_keys: %w[AZURE_SPEECH_KEY],
      setting_keys: [ Keys::SPEECH_AZURE_REGION, Keys::SPEECH_AZURE_LANGUAGE, Keys::SPEECH_AZURE_VOICE ]
    },
    {
      key: "storage.garage",
      category: Category::STORAGE,
      label: "Garage S3",
      env_keys: %w[S3_ACCESS_KEY S3_SECRET_KEY],
      setting_keys: [
        Keys::STORAGE_S3_BUCKET,
        Keys::STORAGE_S3_ENDPOINT,
        Keys::STORAGE_S3_PUBLIC_ENDPOINT,
        Keys::STORAGE_S3_REGION,
        Keys::STORAGE_S3_FOLDER_PREFIX,
        Keys::STORAGE_S3_ADMIN_ENDPOINT
      ]
    },
    {
      key: "storage.cloudinary",
      category: Category::STORAGE,
      label: "Cloudinary",
      env_keys: %w[CLOUDINARY_CLOUD_NAME CLOUDINARY_API_KEY CLOUDINARY_API_SECRET],
      setting_keys: [ Keys::STORAGE_PROVIDER ]
    }
  ].map { |entry|
    {
      key: entry[:key].freeze,
      category: entry[:category],
      label: entry[:label].freeze,
      env_keys: entry[:env_keys].map(&:freeze).freeze,
      setting_keys: entry[:setting_keys].freeze
    }.freeze
  }.freeze
end
