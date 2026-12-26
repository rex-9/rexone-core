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
    MEDIA        = "media".freeze

    ALL = [
      GENERAL,
      AUTH,
      EMAIL,
      NOTIFICATION,
      PAYMENT,
      AI,
      SPEECH,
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
    PAYMENT_STRIPE_SUCCESS_PATH = "payment.stripe_success_path".freeze
    PAYMENT_STRIPE_CANCEL_PATH  = "payment.stripe_cancel_path".freeze
    PAYMENT_BATCH_COUPON_LIMIT  = "payment.batch_coupon_limit".freeze
    PAYMENT_IAP_IOS_ENABLED     = "payment.iap_ios_enabled".freeze
    PAYMENT_IAP_ANDROID_ENABLED = "payment.iap_android_enabled".freeze

    # AI
    AI_DEFAULT_PROVIDER    = "ai.default_provider".freeze
    AI_DEPRECATED_MODELS   = "ai.deprecated_models".freeze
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
    SPEECH_SERVICE_BASE_URL                = "speech.service_base_url".freeze
    SPEECH_TTS_ENDPOINT_PATH               = "speech.tts_endpoint_path".freeze
    SPEECH_STT_ENDPOINT_PATH               = "speech.stt_endpoint_path".freeze
    SPEECH_STT_PROVIDER                    = "speech.stt_provider".freeze
    SPEECH_GEMINI_STT_MODEL                = "speech.gemini_stt_model".freeze
    SPEECH_GEMINI_LIVE_MODEL               = "speech.gemini_live_model".freeze
    SPEECH_GEMINI_LIVE_FALLBACK_MODEL      = "speech.gemini_live_fallback_model".freeze
    SPEECH_GEMINI_FALLBACK_MODEL           = "speech.gemini_fallback_model".freeze
    SPEECH_LIVE_IDLE_TIMEOUT_SECONDS       = "speech.live_idle_timeout_seconds".freeze
    SPEECH_LIVE_MAX_SESSION_SECONDS        = "speech.live_max_session_seconds".freeze
    SPEECH_AZURE_REGION                    = "speech.azure_region".freeze
    SPEECH_AZURE_LANGUAGE                  = "speech.azure_language".freeze
    SPEECH_AZURE_VOICE                     = "speech.azure_voice".freeze
    SPEECH_GEMINI_LIVE_AUDIO_USD_PER_MINUTE = "speech.gemini_live_audio_usd_per_minute".freeze
    SPEECH_AZURE_STT_USD_PER_MINUTE        = "speech.azure_stt_usd_per_minute".freeze
    SPEECH_AZURE_TTS_USD_PER_MILLION_CHARS = "speech.azure_tts_usd_per_million_chars".freeze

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
      default_value: "604800",
      required: true,
      min: 60
    },
    {
      key: Keys::AUTH_CONFIRM_CODE_WITHIN_SECONDS,
      category: Category::AUTH,
      label: "Confirmation Code Window (seconds)",
      description: "How long a 6-digit email verification code remains valid before expiring.",
      value_type: ValueType::INTEGER,
      default_value: "600",
      required: true,
      min: 60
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
      default_value: "support@#{AppConfig::SMTP_DOMAIN}",
      required: true
    },
    {
      key: Keys::EMAIL_BREVO_BASE_URL,
      category: Category::EMAIL,
      label: "Brevo API Base URL",
      description: "REST endpoint base URL for the Brevo transactional email provider.",
      value_type: ValueType::URL,
      default_value: "https://api.brevo.com/v3",
      required: true
    },

    # Notification (4)
    {
      key: Keys::NOTIFICATION_ONE_SIGNAL_DEFAULT_SOUND,
      category: Category::NOTIFICATION,
      label: "OneSignal Default Push Sound",
      description: "Sound resource name played for incoming OneSignal push notifications.",
      value_type: ValueType::STRING,
      default_value: "default",
      required: true
    },
    {
      key: Keys::NOTIFICATION_READ_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Read Notification Retention (days)",
      description: "Days before read in-app notifications are cleaned up by the background job.",
      value_type: ValueType::INTEGER,
      default_value: "30",
      required: true,
      min: 1
    },
    {
      key: Keys::NOTIFICATION_UNREAD_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Unread Notification Retention (days)",
      description: "Days before unread in-app notifications are cleaned up by the background job.",
      value_type: ValueType::INTEGER,
      default_value: "90",
      required: true,
      min: 1
    },
    {
      key: Keys::NOTIFICATION_DISCARDED_RETENTION_DAYS,
      category: Category::NOTIFICATION,
      label: "Discarded Notification Retention (days)",
      description: "Days before soft-deleted notifications are permanently purged.",
      value_type: ValueType::INTEGER,
      default_value: "7",
      required: true,
      min: 1
    },

    # Payment (5)
    {
      key: Keys::PAYMENT_STRIPE_SUCCESS_PATH,
      category: Category::PAYMENT,
      label: "Stripe Checkout Success Path",
      description: "Relative client path appended to CLIENT_BASE_URL when a Stripe checkout session completes.",
      value_type: ValueType::STRING,
      default_value: "/payment/success",
      required: true
    },
    {
      key: Keys::PAYMENT_STRIPE_CANCEL_PATH,
      category: Category::PAYMENT,
      label: "Stripe Checkout Cancel Path",
      description: "Relative client path appended to CLIENT_BASE_URL when a user cancels Stripe checkout.",
      value_type: ValueType::STRING,
      default_value: "/payment/cancel",
      required: true
    },
    {
      key: Keys::PAYMENT_BATCH_COUPON_LIMIT,
      category: Category::PAYMENT,
      label: "Batch Coupon Generation Limit",
      description: "Maximum number of coupons allowed in a single batch creation request.",
      value_type: ValueType::INTEGER,
      default_value: "100",
      required: true,
      min: 1,
      max: 1000
    },
    {
      key: Keys::PAYMENT_IAP_IOS_ENABLED,
      category: Category::PAYMENT,
      label: "Enable Apple App Store IAP",
      description: "Enable Apple App Store in-app purchases on iOS clients. When enabled, iOS paid checkout is restricted strictly to Apple App Store IAP.",
      value_type: ValueType::BOOLEAN,
      default_value: "false",
      is_public: true
    },
    {
      key: Keys::PAYMENT_IAP_ANDROID_ENABLED,
      category: Category::PAYMENT,
      label: "Enable Google Play IAP",
      description: "Enable Google Play in-app purchases on Android clients. When enabled, Android paid checkout is restricted strictly to Google Play IAP.",
      value_type: ValueType::BOOLEAN,
      default_value: "false",
      is_public: true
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
      key: Keys::AI_DEPRECATED_MODELS,
      category: Category::AI,
      label: "Deprecated AI Models",
      description: "Comma-separated provider:model identifiers retired by upstream providers and excluded from selectable dropdowns.",
      value_type: ValueType::STRING,
      default_value: ""
    },
    {
      key: Keys::AI_PRICING_REGISTRY_URL,
      category: Category::AI,
      label: "AI Pricing Registry URL",
      description: "Remote JSON registry URL fetched when syncing token costs per AI model.",
      value_type: ValueType::URL,
      default_value: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json",
      required: true
    },
    {
      key: Keys::AI_DEEPSEEK_BASE_URL,
      category: Category::AI,
      label: "DeepSeek Base URL",
      description: "API endpoint base URL for DeepSeek completions.",
      value_type: ValueType::URL,
      default_value: "https://api.deepseek.com",
      required: true
    },
    {
      key: Keys::AI_DEEPSEEK_MODEL,
      category: Category::AI,
      label: "DeepSeek Default Model",
      description: "Default DeepSeek model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "deepseek-chat",
      required: true
    },
    {
      key: Keys::AI_GEMINI_BASE_URL,
      category: Category::AI,
      label: "Google Gemini Base URL",
      description: "OpenAI-compatible endpoint base URL for Google Gemini completions.",
      value_type: ValueType::URL,
      default_value: "https://generativelanguage.googleapis.com/v1beta/openai",
      required: true
    },
    {
      key: Keys::AI_GEMINI_MODEL,
      category: Category::AI,
      label: "Google Gemini Default Model",
      description: "Default Gemini model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "gemini-3.8-flash",
      required: true
    },
    {
      key: Keys::AI_OPENAI_BASE_URL,
      category: Category::AI,
      label: "OpenAI Base URL",
      description: "API endpoint base URL for OpenAI completions.",
      value_type: ValueType::URL,
      default_value: "https://api.openai.com/v1",
      required: true
    },
    {
      key: Keys::AI_OPENAI_MODEL,
      category: Category::AI,
      label: "OpenAI Default Model",
      description: "Default OpenAI model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "gpt-4o-mini",
      required: true
    },
    {
      key: Keys::AI_ANTHROPIC_BASE_URL,
      category: Category::AI,
      label: "Anthropic Base URL",
      description: "API endpoint base URL for Anthropic Claude completions.",
      value_type: ValueType::URL,
      default_value: "https://api.anthropic.com/v1",
      required: true
    },
    {
      key: Keys::AI_ANTHROPIC_MODEL,
      category: Category::AI,
      label: "Anthropic Default Model",
      description: "Default Anthropic model identifier used when no profile override is specified.",
      value_type: ValueType::STRING,
      default_value: "claude-sonnet-4-6",
      required: true
    },

    # Speech (6)
    {
      key: Keys::SPEECH_SERVICE_BASE_URL,
      category: Category::SPEECH,
      label: "Speech Service Base URL",
      description: "Base URL for custom self-hosted TTS/STT speech HTTP microservice.",
      value_type: ValueType::URL,
      default_value: ""
    },
    {
      key: Keys::SPEECH_TTS_ENDPOINT_PATH,
      category: Category::SPEECH,
      label: "TTS Endpoint Path",
      description: "Relative path on the speech microservice for text-to-speech requests.",
      value_type: ValueType::STRING,
      default_value: "/ssml-to-speech",
      required: true
    },
    {
      key: Keys::SPEECH_STT_ENDPOINT_PATH,
      category: Category::SPEECH,
      label: "STT Endpoint Path",
      description: "Relative path on the speech microservice for speech-to-text requests.",
      value_type: ValueType::STRING,
      default_value: "/speech-to-text",
      required: true
    },
    {
      key: Keys::SPEECH_STT_PROVIDER,
      category: Category::SPEECH,
      label: "Speech STT Provider",
      description: "Active speech-to-text provider for live and batch transcription.",
      value_type: ValueType::STRING,
      default_value: "gemini",
      allowed_values: %w[gemini azure]
    },
    {
      key: Keys::SPEECH_GEMINI_STT_MODEL,
      category: Category::SPEECH,
      label: "Gemini Batch STT Model",
      description: "Primary Gemini model used for batch audio transcription.",
      value_type: ValueType::STRING,
      default_value: "gemini-3.8-flash",
      required: true
    },
    {
      key: Keys::SPEECH_GEMINI_LIVE_MODEL,
      category: Category::SPEECH,
      label: "Gemini Live STT Model",
      description: "Primary Gemini Live model used for streaming transcription.",
      value_type: ValueType::STRING,
      default_value: "gemini-transcribe-live-1",
      required: true
    },
    {
      key: Keys::SPEECH_GEMINI_LIVE_FALLBACK_MODEL,
      category: Category::SPEECH,
      label: "Gemini Live STT Fallback Model",
      description: "Fallback Gemini Live model used when the primary live model disconnects.",
      value_type: ValueType::STRING,
      default_value: "gemini-3.5-transcribe-live",
      required: true
    },
    {
      key: Keys::SPEECH_GEMINI_FALLBACK_MODEL,
      category: Category::SPEECH,
      label: "Gemini Batch STT Fallback Model",
      description: "Fallback Gemini model used when the primary batch STT model fails.",
      value_type: ValueType::STRING,
      default_value: "gemini-3.6-flash",
      required: true
    },
    {
      key: Keys::SPEECH_LIVE_IDLE_TIMEOUT_SECONDS,
      category: Category::SPEECH,
      label: "Live STT Idle Timeout (seconds)",
      description: "Close idle live STT sessions after this many seconds without audio.",
      value_type: ValueType::INTEGER,
      default_value: "30",
      required: true,
      min: 5,
      max: 600
    },
    {
      key: Keys::SPEECH_LIVE_MAX_SESSION_SECONDS,
      category: Category::SPEECH,
      label: "Live STT Max Session Duration (seconds)",
      description: "Rotate upstream live STT sockets proactively after this duration.",
      value_type: ValueType::INTEGER,
      default_value: "480",
      required: true,
      min: 60,
      max: 3600
    },
    {
      key: Keys::SPEECH_AZURE_REGION,
      category: Category::SPEECH,
      label: "Azure Speech Region",
      description: "Azure Cognitive Services region identifier (e.g. southeastasia).",
      value_type: ValueType::STRING,
      default_value: "southeastasia",
      required: true
    },
    {
      key: Keys::SPEECH_AZURE_LANGUAGE,
      category: Category::SPEECH,
      label: "Azure Speech Language",
      description: "Default BCP-47 speech recognition & synthesis locale (e.g. en-US).",
      value_type: ValueType::STRING,
      default_value: "en-US",
      required: true
    },
    {
      key: Keys::SPEECH_AZURE_VOICE,
      category: Category::SPEECH,
      label: "Azure Speech Voice",
      description: "Default Azure Neural TTS voice identifier.",
      value_type: ValueType::STRING,
      default_value: "en-US-AvaNeural",
      required: true
    },
    {
      key: Keys::SPEECH_GEMINI_LIVE_AUDIO_USD_PER_MINUTE,
      category: Category::SPEECH,
      label: "Gemini Live Audio Rate (USD / min)",
      description: "Blended USD per minute cost for Gemini Live audio transcription when token usage is not returned.",
      value_type: ValueType::DECIMAL,
      default_value: "0.009",
      required: true,
      min: 0
    },
    {
      key: Keys::SPEECH_AZURE_STT_USD_PER_MINUTE,
      category: Category::SPEECH,
      label: "Azure STT Rate (USD / min)",
      description: "USD per minute billing rate for Azure Speech-to-Text sessions.",
      value_type: ValueType::DECIMAL,
      default_value: "0.016667",
      required: true,
      min: 0
    },
    {
      key: Keys::SPEECH_AZURE_TTS_USD_PER_MILLION_CHARS,
      category: Category::SPEECH,
      label: "Azure Neural TTS Rate (USD / 1M chars)",
      description: "USD per 1 million characters billing rate for Azure Neural Text-to-Speech synthesis.",
      value_type: ValueType::DECIMAL,
      default_value: "15.0",
      required: true,
      min: 0
    },

    # Media (23)
    {
      key: Keys::MEDIA_MAX_VIDEO_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Video Upload Size (MB)",
      description: "Maximum allowed video file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "300",
      required: true,
      min: 1,
      is_public: true
    },
    {
      key: Keys::MEDIA_MAX_AUDIO_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Audio Upload Size (MB)",
      description: "Maximum allowed audio file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "100",
      required: true,
      min: 1,
      is_public: true
    },
    {
      key: Keys::MEDIA_MAX_IMAGE_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Image Upload Size (MB)",
      description: "Maximum allowed image file size in megabytes during upload.",
      value_type: ValueType::INTEGER,
      default_value: "10",
      required: true,
      min: 1,
      is_public: true
    },
    {
      key: Keys::MEDIA_MAX_OTHER_SIZE_MB,
      category: Category::MEDIA,
      label: "Max Other File Upload Size (MB)",
      description: "Maximum allowed size in megabytes for non-media document/archive uploads.",
      value_type: ValueType::INTEGER,
      default_value: "30",
      required: true,
      min: 1,
      is_public: true
    },
    {
      key: Keys::MEDIA_VIDEO_CRF,
      category: Category::MEDIA,
      label: "Video Compression CRF",
      description: "FFmpeg Constant Rate Factor (0–51, lower means higher visual quality).",
      value_type: ValueType::INTEGER,
      default_value: "23",
      required: true,
      min: 0,
      max: 51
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
      default_value: "1920",
      required: true,
      min: 64
    },
    {
      key: Keys::MEDIA_VIDEO_MAX_HEIGHT,
      category: Category::MEDIA,
      label: "Video Max Height (px)",
      description: "Maximum vertical resolution when transcoding uploaded videos.",
      value_type: ValueType::INTEGER,
      default_value: "1080",
      required: true,
      min: 64
    },
    {
      key: Keys::MEDIA_VIDEO_MAX_BITRATE,
      category: Category::MEDIA,
      label: "Video Max Bitrate",
      description: "FFmpeg maximum video bitrate target (e.g. 5M).",
      value_type: ValueType::STRING,
      default_value: "5M",
      required: true
    },
    {
      key: Keys::MEDIA_VIDEO_BUFFER_SIZE,
      category: Category::MEDIA,
      label: "Video VBV Buffer Size",
      description: "FFmpeg rate-control buffer size (e.g. 10M).",
      value_type: ValueType::STRING,
      default_value: "10M",
      required: true
    },
    {
      key: Keys::MEDIA_VIDEO_AUDIO_BITRATE,
      category: Category::MEDIA,
      label: "Video Audio Track Bitrate",
      description: "FFmpeg audio track bitrate for transcoded videos (e.g. 128k).",
      value_type: ValueType::STRING,
      default_value: "128k",
      required: true
    },
    {
      key: Keys::MEDIA_VIDEO_CODEC,
      category: Category::MEDIA,
      label: "Video Codec",
      description: "FFmpeg video encoder codec (e.g. libx264).",
      value_type: ValueType::STRING,
      default_value: "libx264",
      required: true
    },
    {
      key: Keys::MEDIA_VIDEO_AUDIO_CODEC,
      category: Category::MEDIA,
      label: "Video Audio Codec",
      description: "FFmpeg audio encoder codec for video files (e.g. aac).",
      value_type: ValueType::STRING,
      default_value: "aac",
      required: true
    },
    {
      key: Keys::MEDIA_AUDIO_BITRATE,
      category: Category::MEDIA,
      label: "Standalone Audio Bitrate",
      description: "FFmpeg bitrate for standalone compressed audio assets (e.g. 128k).",
      value_type: ValueType::STRING,
      default_value: "128k",
      required: true
    },
    {
      key: Keys::MEDIA_AUDIO_CODEC,
      category: Category::MEDIA,
      label: "Standalone Audio Codec",
      description: "FFmpeg audio encoder codec for standalone audio uploads.",
      value_type: ValueType::STRING,
      default_value: "aac",
      required: true
    },
    {
      key: Keys::MEDIA_IMAGE_JPEG_QUALITY,
      category: Category::MEDIA,
      label: "JPEG Image Quality",
      description: "libvips JPEG compression quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "82",
      required: true,
      min: 1,
      max: 100
    },
    {
      key: Keys::MEDIA_IMAGE_PNG_QUALITY,
      category: Category::MEDIA,
      label: "PNG Image Quality",
      description: "libvips palette PNG quantization quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "82",
      required: true,
      min: 1,
      max: 100
    },
    {
      key: Keys::MEDIA_IMAGE_PNG_COMPRESSION,
      category: Category::MEDIA,
      label: "PNG Zlib Compression Level",
      description: "libvips PNG zlib compression effort (0–9).",
      value_type: ValueType::INTEGER,
      default_value: "9",
      required: true,
      min: 0,
      max: 9
    },
    {
      key: Keys::MEDIA_IMAGE_WEBP_QUALITY,
      category: Category::MEDIA,
      label: "WebP Image Quality",
      description: "libvips WebP compression quality percentage (1–100).",
      value_type: ValueType::INTEGER,
      default_value: "80",
      required: true,
      min: 1,
      max: 100
    },
    {
      key: Keys::MEDIA_IMAGE_MAX_WIDTH,
      category: Category::MEDIA,
      label: "Image Max Width (px)",
      description: "Maximum image width in pixels when compressing or rasterizing SVGs.",
      value_type: ValueType::INTEGER,
      default_value: "1920",
      required: true,
      min: 64
    },
    {
      key: Keys::MEDIA_IMAGE_MAX_HEIGHT,
      category: Category::MEDIA,
      label: "Image Max Height (px)",
      description: "Maximum image height in pixels when compressing or rasterizing SVGs.",
      value_type: ValueType::INTEGER,
      default_value: "1080",
      required: true,
      min: 64
    },
    {
      key: Keys::MEDIA_MAX_COMPRESSION_PASSES,
      category: Category::MEDIA,
      label: "Max Compression Passes",
      description: "Maximum compression passes allowed per media asset before marking optimal.",
      value_type: ValueType::INTEGER,
      default_value: "2",
      required: true,
      min: 1,
      max: 10
    },
    {
      key: Keys::MEDIA_PLAYBACK_URL_TTL_SECONDS,
      category: Category::MEDIA,
      label: "Playback URL TTL (seconds)",
      description: "Expiration lifetime in seconds for signed media playback URLs.",
      value_type: ValueType::INTEGER,
      default_value: "3600",
      required: true,
      min: 60
    }
  ].map(&:freeze).freeze

  REGISTRY_BY_KEY = REGISTRY.index_by { |entry| entry[:key] }.freeze

  INTEGRATION_REQUIREMENTS = [
    {
      key: "ai.deepseek",
      category: Category::AI,
      label: "DeepSeek",
      env_keys: %w[DEEPSEEK_API_KEY],
      setting_keys: [ Keys::AI_DEEPSEEK_BASE_URL, Keys::AI_DEEPSEEK_MODEL ],
      active_when: { key: Keys::AI_DEFAULT_PROVIDER, value: "deepseek" }
    },
    {
      key: "ai.gemini",
      category: Category::AI,
      label: "Google Gemini",
      env_keys: %w[GEMINI_API_KEY],
      setting_keys: [ Keys::AI_GEMINI_BASE_URL, Keys::AI_GEMINI_MODEL ],
      active_when: { key: Keys::AI_DEFAULT_PROVIDER, value: "gemini" }
    },
    {
      key: "ai.openai",
      category: Category::AI,
      label: "OpenAI",
      env_keys: %w[OPENAI_API_KEY],
      setting_keys: [ Keys::AI_OPENAI_BASE_URL, Keys::AI_OPENAI_MODEL ],
      active_when: { key: Keys::AI_DEFAULT_PROVIDER, value: "openai" }
    },
    {
      key: "ai.anthropic",
      category: Category::AI,
      label: "Anthropic",
      env_keys: %w[ANTHROPIC_API_KEY],
      setting_keys: [ Keys::AI_ANTHROPIC_BASE_URL, Keys::AI_ANTHROPIC_MODEL ],
      active_when: { key: Keys::AI_DEFAULT_PROVIDER, value: "anthropic" }
    },
    {
      key: "email.one_signal",
      category: Category::EMAIL,
      label: "OneSignal Email",
      env_keys: %w[ONE_SIGNAL_APP_ID ONE_SIGNAL_API_KEY],
      setting_keys: [ Keys::EMAIL_PROVIDER, Keys::EMAIL_FROM_ADDRESS ],
      active_when: { key: Keys::EMAIL_PROVIDER, value: "one_signal" }
    },
    {
      key: "email.brevo",
      category: Category::EMAIL,
      label: "Brevo",
      env_keys: %w[BREVO_API_KEY],
      setting_keys: [ Keys::EMAIL_BREVO_BASE_URL ],
      active_when: { key: Keys::EMAIL_PROVIDER, value: "brevo" }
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
      setting_keys: [ Keys::PAYMENT_STRIPE_SUCCESS_PATH, Keys::PAYMENT_STRIPE_CANCEL_PATH ]
    },
    {
      key: "payment.app_store",
      category: Category::PAYMENT,
      label: "Apple App Store IAP",
      env_keys: %w[APPLE_APP_STORE_BUNDLE_ID APPLE_APP_STORE_ISSUER_ID APPLE_APP_STORE_KEY_ID APPLE_APP_STORE_PRIVATE_KEY],
      setting_keys: [ Keys::PAYMENT_IAP_IOS_ENABLED ],
      active_when: { key: Keys::PAYMENT_IAP_IOS_ENABLED, value: "true" }
    },
    {
      key: "payment.google_play",
      category: Category::PAYMENT,
      label: "Google Play IAP",
      env_keys: %w[GOOGLE_PLAY_PACKAGE_NAME GOOGLE_PLAY_SERVICE_ACCOUNT_JSON],
      setting_keys: [ Keys::PAYMENT_IAP_ANDROID_ENABLED ],
      active_when: { key: Keys::PAYMENT_IAP_ANDROID_ENABLED, value: "true" }
    },
    {
      key: "speech.gemini",
      category: Category::SPEECH,
      label: "Gemini Speech",
      env_keys: %w[GEMINI_API_KEY],
      setting_keys: [
        Keys::SPEECH_STT_PROVIDER,
        Keys::SPEECH_GEMINI_STT_MODEL,
        Keys::SPEECH_GEMINI_LIVE_MODEL,
        Keys::SPEECH_GEMINI_LIVE_FALLBACK_MODEL,
        Keys::SPEECH_GEMINI_FALLBACK_MODEL,
        Keys::SPEECH_GEMINI_LIVE_AUDIO_USD_PER_MINUTE
      ],
      active_when: { key: Keys::SPEECH_STT_PROVIDER, value: "gemini" }
    },
    {
      key: "speech.azure",
      category: Category::SPEECH,
      label: "Azure Speech",
      env_keys: %w[AZURE_SPEECH_KEY],
      setting_keys: [
        Keys::SPEECH_AZURE_REGION,
        Keys::SPEECH_AZURE_LANGUAGE,
        Keys::SPEECH_AZURE_VOICE,
        Keys::SPEECH_AZURE_STT_USD_PER_MINUTE,
        Keys::SPEECH_AZURE_TTS_USD_PER_MILLION_CHARS
      ]
    }
  ].map { |entry|
    {
      key: entry[:key].freeze,
      category: entry[:category],
      label: entry[:label].freeze,
      env_keys: entry[:env_keys].map(&:freeze).freeze,
      setting_keys: entry[:setting_keys].freeze,
      active_when: entry[:active_when]&.freeze
    }.freeze
  }.freeze
end
