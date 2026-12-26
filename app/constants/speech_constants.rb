# frozen_string_literal: true

# app/constants/speech_constants.rb

module SpeechConstants
  module Live
    TYPE_PARTIAL = "partial".freeze
    TYPE_FINAL = "final".freeze
    TYPE_ERROR = "error".freeze

    PATH_SPEECH_CONFIG = "speech.config".freeze
    PATH_AUDIO = "audio".freeze
    PATH_HYPOTHESIS = "speech.hypothesis".freeze
    PATH_PHRASE = "speech.phrase".freeze

    HEADER_SUBSCRIPTION_KEY = "Ocp-Apim-Subscription-Key".freeze
    HEADER_CONNECTION_ID = "X-ConnectionId".freeze
    AUDIO_CONTENT_TYPE = "audio/x-wav".freeze
    CONFIG_CONTENT_TYPE = "application/json; charset=utf-8".freeze

    AUDIO_SAMPLE_RATE = 16_000
    AUDIO_BITS_PER_SAMPLE = 16
    AUDIO_CHANNELS = 1
    # Azure caps one audio message at 8192 bytes including its header block.
    MAX_AUDIO_CHUNK_BYTES = 4096
    # Live audio has no known length, so the RIFF size fields stay maxed out.
    RIFF_STREAM_SIZE = 0xFFFFFFFF

    RECOGNITION_PATH = "/speech/recognition/conversation/cognitiveservices/v1".freeze
    AZURE_HOST_TEMPLATE = "wss://%<region>s.stt.speech.microsoft.com".freeze
    FORMAT = "simple".freeze
    STREAM_PREFIX = "speech_live_user".freeze
    AUDIO_BYTES_PER_SECOND = AUDIO_SAMPLE_RATE * (AUDIO_BITS_PER_SAMPLE / 8) * AUDIO_CHANNELS
    SYSTEM_NAME = "#{AppConfig::APP_SLUG}-core".freeze
    SYSTEM_VERSION = (AppConfig::APP_VERSION.presence || "1.0.0").freeze
    OS_PLATFORM = case RUBY_PLATFORM.to_s.downcase
    when /darwin/ then "macOS"
    when /linux/ then "Linux"
    when /mswin|mingw|cygwin/ then "Windows"
    else "Unknown"
    end.freeze

    def self.idle_timeout_seconds
      SettingService.get(SettingConstants::Keys::SPEECH_LIVE_IDLE_TIMEOUT_SECONDS).to_i
    end

    def self.max_session_seconds
      SettingService.get(SettingConstants::Keys::SPEECH_LIVE_MAX_SESSION_SECONDS).to_i
    end
  end

  module Stt
    AUDIO = "audio".freeze
    AUDIO_URL = "audioUrl".freeze
    AZURE_WAV_CONTENT_TYPE = "audio/wav; codecs=audio/pcm; samplerate=16000".freeze
    AZURE_ACCEPT_JSON = "application/json".freeze
  end

  module Tts
    CONTENT_TYPE = "audio/mpeg".freeze
    FILENAME = "speech.mp3".freeze

    TEXT = "text".freeze
    VOICE_NAME = "voiceName".freeze
    RETURN_FILE = "returnFile".freeze
    AUDIO = "audio".freeze

    # Azure Speech REST synthesis
    AZURE_HOST_TEMPLATE = "https://%<region>s.tts.speech.microsoft.com".freeze
    AZURE_PATH = "/cognitiveservices/v1".freeze
    AZURE_OUTPUT_FORMAT = "audio-16khz-128kbitrate-mono-mp3".freeze
    AZURE_SSML_CONTENT_TYPE = "application/ssml+xml".freeze
    AZURE_USER_AGENT = "#{AppConfig::APP_SLUG}-core".freeze
    AZURE_FALLBACK_MODEL = "azure-tts".freeze
    HEADER_OUTPUT_FORMAT = "X-Microsoft-OutputFormat".freeze
    HEADER_USER_AGENT = "User-Agent".freeze
  end

  module Mmi
    VOCABULARY_LIMIT = 80
    VOCABULARY_MAX_LENGTH = 60

    CORE_VOCABULARY = [
      AppConfig::APP_NAME, "chat", "message", "summary", "transcript",
      "file", "document", "upload", "API", "AI", "latest version",
      "version", "deploy", "production", "staging", "review", "dashboard"
    ].freeze

    TRANSCRIPTION_RULES = <<~RULES.freeze
      Mixed-Multilingual Intelligence (MMI) transcription rules:
      - Speakers often code-switch rapidly within the same sentence (for example: သားကြီး AI latest version က အရမ်းလန်းနေရောပဲ မင်း try ပြီးပြီလား).
      - ALWAYS transcribe Burmese/Myanmar speech strictly in standard Myanmar Unicode script (မြန်မာ).
      - NEVER romanize or phonetically transliterate Burmese into Latin letters (never write approximations like "Mingla ba", "chan lo ro ga", or "ba be ya").
      - Keep English, Chinese, adopted/loan words, acronyms, brand/product names, and technical terms verbatim in their original script (such as AI, latest version, try, file, screenshot, QA, API).
      - NEVER drift into unrelated languages or scripts (such as Hindi/Devanagari, Thai, or Spanish) on Burmese/English mixed audio.
    RULES
  end
end
