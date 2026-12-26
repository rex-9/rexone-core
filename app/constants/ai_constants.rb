# frozen_string_literal: true

# app/constants/ai_constants.rb
module AiConstants
  module AiPrompt
    DEFAULT_ANALYSIS = "sentiment".freeze
  end

  module Provider
    DEEPSEEK  = "deepseek".freeze
    GEMINI    = "gemini".freeze
    OPENAI    = "openai".freeze
    ANTHROPIC = "anthropic".freeze
    # Speech-only provider (live/batch STT sessions); never used by LLM profiles.
    AZURE     = "azure".freeze

    ALL = [ DEEPSEEK, GEMINI, OPENAI, ANTHROPIC ].freeze

    NON_CHAT_MODEL_PATTERNS = [
      /(?:^|[-_.])(?:transcribe|live|tts|stt|whisper|speech|audio|realtime|duplex)(?:$|[-_.])/i,
      /(?:^|[-_.])(?:embedding|embed|imagen|image|veo|lyria|dall-e|sora|moderation|rerank|aqa|nano-banana|genie|omni)(?:$|[-_.])/i,
      /(?:^|[-_.])(?:robotics|streaming|computer-use|deep-research|decision|customtools|gemma|learnlm|medlm|helium|eap|tuning)(?:$|[-_.])/i,
      /-audio-preview/i
    ].freeze

    PREVIEW_MODEL_PATTERN = /(?:^|[-_.])(?:preview|exp|experimental|beta)(?:$|[-_.])/i
    VERSION_SUFFIX_PATTERN = /-\d{3}(?:\z|-)|-\d{4}-\d{2}-\d{2}\z|-\d{2}-\d{4}\z/

    VISION_PROVIDERS = [ GEMINI, OPENAI, ANTHROPIC ].freeze

    def self.supports_vision?(provider)
      VISION_PROVIDERS.include?(provider.to_s.strip.downcase)
    end

    def self.chat_model?(model)
      name = model.to_s.strip
      return false if name.blank?

      NON_CHAT_MODEL_PATTERNS.none? { |pattern| name.match?(pattern) }
    end

    def self.fallback_chat_model?(model)
      name = model.to_s.strip
      return false unless chat_model?(name)
      return false if name.match?(PREVIEW_MODEL_PATTERN)
      return false if name.match?(VERSION_SUFFIX_PATTERN)

      true
    end

    def self.live_transcribe_model?(model)
      name = model.to_s.strip.downcase
      return false if name.match?(PREVIEW_MODEL_PATTERN)

      name.include?("transcribe") && name.include?("live")
    end

    def self.supports_verbatim_live_transcription?(model)
      name = model.to_s.sub(%r{\Amodels/}, "").strip.downcase
      name.match?(/\Agemini-transcribe-live(?:-|\z)/)
    end

    GEMINI_MODELS = %w[
      gemini-3.5-flash-lite
      gemini-3.6-flash
      gemini-3.8-flash
      gemini-3.1-flash-lite
      gemini-3.1-pro-preview
      gemini-4-hydrogen
      gemini-4-neon
      gemini-4-argon
      gemini-4-carbon
    ].freeze

    DEEPSEEK_MODELS = %w[
      deepseek-chat
      deepseek-reasoner
      deepseek-v4-flash
      deepseek-v4-pro
    ].freeze

    OPENAI_MODELS = %w[
      gpt-4o-mini
      gpt-4.1-mini
      gpt-5-mini
      gpt-5.4-mini
      gpt-6-luna
      gpt-6.1-sol
    ].freeze

    ANTHROPIC_MODELS = %w[
      claude-haiku-4-5
      claude-sonnet-4-6
      claude-opus-4-6
      claude-haiku-5-5
      claude-sonnet-5-5
      claude-opus-5-5
    ].freeze

    FALLBACK_MODELS = {
      GEMINI => %w[
        gemini-3.5-flash-lite
        gemini-3.6-flash
        gemini-3.8-flash
        gemini-4-hydrogen
      ].freeze,
      DEEPSEEK => %w[
        deepseek-chat
        deepseek-v4-flash
      ].freeze,
      OPENAI => %w[
        gpt-4o-mini
        gpt-4.1-mini
        gpt-5-mini
        gpt-6-luna
      ].freeze,
      ANTHROPIC => %w[
        claude-haiku-4-5
        claude-sonnet-4-6
        claude-haiku-5-5
        claude-sonnet-5-5
      ].freeze
    }.freeze

    DEPRECATED_MODEL_PATTERNS = [
      /\Agemini-(?:1\.|2\.0|2\.5)/i,
      /\Agemini-3-pro-preview\z/i,
      /\Agemini-3\.1-flash-lite-preview\z/i
    ].freeze

    SPECS = {
      DEEPSEEK => {
        label:        "DeepSeek",
        client:       Ai::Providers::DeepSeek,
        api_key:      -> { AppConfig::DEEPSEEK_API_KEY },
        base_url_key: SettingConstants::Keys::AI_DEEPSEEK_BASE_URL,
        model_key:    SettingConstants::Keys::AI_DEEPSEEK_MODEL,
        models:       DEEPSEEK_MODELS
      }.freeze,
      GEMINI => {
        label:        "Google Gemini",
        client:       Ai::Providers::Gemini,
        api_key:      -> { AppConfig::GEMINI_API_KEY },
        base_url_key: SettingConstants::Keys::AI_GEMINI_BASE_URL,
        model_key:    SettingConstants::Keys::AI_GEMINI_MODEL,
        models:       GEMINI_MODELS
      }.freeze,
      OPENAI => {
        label:        "OpenAI",
        client:       Ai::Providers::OpenAi,
        api_key:      -> { AppConfig::OPENAI_API_KEY },
        base_url_key: SettingConstants::Keys::AI_OPENAI_BASE_URL,
        model_key:    SettingConstants::Keys::AI_OPENAI_MODEL,
        models:       OPENAI_MODELS
      }.freeze,
      ANTHROPIC => {
        label:        "Anthropic",
        client:       Ai::Providers::Anthropic,
        api_key:      -> { AppConfig::ANTHROPIC_API_KEY },
        base_url_key: SettingConstants::Keys::AI_ANTHROPIC_BASE_URL,
        model_key:    SettingConstants::Keys::AI_ANTHROPIC_MODEL,
        models:       ANTHROPIC_MODELS
      }.freeze
    }.freeze

    def self.config_for(key)
      spec = SPECS[key.to_s.downcase]
      return nil unless spec

      {
        label:    spec[:label],
        client:   spec[:client],
        api_key:  spec[:api_key].call,
        base_url: SettingService.get(spec[:base_url_key]),
        model:    SettingService.get(spec[:model_key])
      }
    end

    def self.default_provider
      configured = SettingService.get(SettingConstants::Keys::AI_DEFAULT_PROVIDER).to_s.downcase
      ALL.include?(configured) ? configured : DEEPSEEK
    end
  end

  module Pricing
    DEFAULT_CURRENCY             = "usd".freeze
    DECIMAL_PRECISION            = 6
    PER_MILLION                  = 1_000_000
    DEFAULT_CACHE_DISCOUNT_RATIO = 0.5
    CACHE_CREATION_MULTIPLIER    = 1.25
    SYNC_OPEN_TIMEOUT            = 5
    SYNC_READ_TIMEOUT            = 10

    # Verified USD per 1M token baseline rates (Dec 2026). Used to seed empty
    # databases offline and as fallback only when no ai_prices row exists.
    BASELINE_RATES = {
      Provider::GEMINI => {
        "gemini-3.5-flash-lite"         => { input: 0.30, cached: 0.03, output: 2.50 }.freeze,
        "gemini-3.6-flash"              => { input: 0.75, cached: 0.075, output: 3.75 }.freeze,
        "gemini-3.8-flash"              => { input: 0.75, cached: 0.075, output: 3.75 }.freeze,
        "gemini-3.5-flash"              => { input: 1.50, cached: 0.15, output: 9.00 }.freeze,
        "gemini-3.1-flash-lite"         => { input: 0.25, cached: 0.025, output: 1.50 }.freeze,
        "gemini-3.1-pro-preview"        => { input: 2.00, cached: 0.20, output: 12.00 }.freeze,
        "gemini-4-hydrogen"             => { input: 1.50, cached: 0.075, output: 7.50 }.freeze,
        "gemini-4-neon"                 => { input: 3.00, cached: 0.15, output: 15.00 }.freeze,
        "gemini-4-argon"                => { input: 4.00, cached: 0.20, output: 20.00 }.freeze,
        "gemini-4-carbon"               => { input: 4.00, cached: 0.20, output: 20.00 }.freeze,
        "gemini-3.5-transcribe"         => { input: 2.00, cached: 2.00, output: 12.00 }.freeze,
        "gemini-3.5-transcribe-live"    => { input: 3.50, cached: 3.50, output: 21.00 }.freeze,
        "gemini-transcribe-1"           => { input: 1.25, cached: 1.25, output: 7.50 }.freeze,
        "gemini-transcribe-live-1"      => { input: 2.50, cached: 2.50, output: 15.00 }.freeze,
        "gemini-3.8-live"               => { input: 0.75, cached: 0.75, output: 4.50 }.freeze,
        "gemini-4-live"                 => { input: 0.75, cached: 0.75, output: 4.50 }.freeze,
        "gemini-3.1-flash-live-preview" => { input: 0.75, cached: 0.75, output: 4.50 }.freeze
      }.freeze,
      Provider::DEEPSEEK => {
        "deepseek-chat"     => { input: 0.28, cached: 0.028, output: 0.42 }.freeze,
        "deepseek-reasoner" => { input: 0.28, cached: 0.028, output: 0.42 }.freeze,
        "deepseek-v4-flash" => { input: 0.30, cached: 0.006, output: 1.20 }.freeze,
        "deepseek-flash"    => { input: 0.30, cached: 0.006, output: 1.20 }.freeze,
        "deepseek-v4-pro"   => { input: 1.32, cached: 0.044, output: 3.96 }.freeze
      }.freeze,
      Provider::OPENAI => {
        "gpt-4o-mini"  => { input: 0.15, cached: 0.075, output: 0.60 }.freeze,
        "gpt-4.1-mini" => { input: 0.40, cached: 0.10, output: 1.60 }.freeze,
        "gpt-4.1-nano" => { input: 0.10, cached: 0.025, output: 0.40 }.freeze,
        "gpt-5-mini"   => { input: 0.25, cached: 0.025, output: 2.00 }.freeze,
        "gpt-5.4-mini" => { input: 0.75, cached: 0.075, output: 4.50 }.freeze,
        "gpt-6-luna"   => { input: 0.10, cached: 0.01, output: 0.50 }.freeze,
        "gpt-6.1-sol"  => { input: 2.00, cached: 0.10, output: 10.00 }.freeze
      }.freeze,
      Provider::ANTHROPIC => {
        "claude-haiku-4-5"  => { input: 1.00, cached: 0.10, output: 5.00 }.freeze,
        "claude-sonnet-4-6" => { input: 3.00, cached: 0.30, output: 15.00 }.freeze,
        "claude-opus-4-6"   => { input: 5.00, cached: 0.50, output: 25.00 }.freeze,
        "claude-haiku-5-5"  => { input: 0.10, cached: 0.01, output: 0.50 }.freeze,
        "claude-sonnet-5-5" => { input: 2.00, cached: 0.10, output: 10.00 }.freeze,
        "claude-opus-5-5"   => { input: 4.00, cached: 0.20, output: 20.00 }.freeze
      }.freeze
    }.freeze

    # Blended USD per minute fallbacks when upstream audio calls omit usageMetadata.
    AUDIO_USD_PER_MINUTE = {
      "gemini-3.5-transcribe-live"    => BigDecimal("0.009"),
      "gemini-transcribe-live-1"      => BigDecimal("0.0064"),
      "gemini-3.8-live"               => BigDecimal("0.0058"),
      "gemini-4-live"                 => BigDecimal("0.0058"),
      "gemini-3.1-flash-live-preview" => BigDecimal("0.0058"),
      "gemini-3.5-transcribe"         => BigDecimal("0.005"),
      "gemini-transcribe-1"           => BigDecimal("0.0032"),
      "gemini-3.8-flash"              => BigDecimal("0.0018"),
      "gemini-3.6-flash"              => BigDecimal("0.0018"),
      "gemini-3.5-flash"              => BigDecimal("0.0038"),
      "gemini-3.5-flash-lite"         => BigDecimal("0.0009")
    }.freeze

    def self.registry_url
      SettingService.get(SettingConstants::Keys::AI_PRICING_REGISTRY_URL)
    end

    module RegistryKeys
      PROVIDER          = "litellm_provider".freeze
      INPUT_COST        = "input_cost_per_token".freeze
      AUDIO_INPUT_COST  = "input_cost_per_audio_token".freeze
      CACHED_INPUT_COST = "cache_read_input_token_cost".freeze
      OUTPUT_COST       = "output_cost_per_token".freeze
    end
  end

  module UsageKeys
    USAGE                            = "usage".freeze
    PROMPT_TOKENS                    = "prompt_tokens".freeze
    COMPLETION_TOKENS                = "completion_tokens".freeze
    TOTAL_TOKENS                     = "total_tokens".freeze
    INPUT_TOKENS                     = "input_tokens".freeze
    OUTPUT_TOKENS                    = "output_tokens".freeze
    CACHED_TOKENS                    = "cached_tokens".freeze
    PROMPT_TOKENS_DETAILS            = "prompt_tokens_details".freeze
    PROMPT_CACHE_HIT_TOKENS          = "prompt_cache_hit_tokens".freeze
    COMPLETION_TOKENS_DETAILS        = "completion_tokens_details".freeze
    REASONING_TOKENS                 = "reasoning_tokens".freeze
    CACHE_READ_INPUT_TOKENS          = "cache_read_input_tokens".freeze
    CACHE_CREATION_INPUT_TOKENS      = "cache_creation_input_tokens".freeze
    USAGE_METADATA                   = "usage_metadata".freeze
    CACHED_CONTENT_TOKEN_COUNT       = "cached_content_token_count".freeze
    PROMPT_TOKEN_COUNT               = "promptTokenCount".freeze
    CANDIDATES_TOKEN_COUNT           = "candidatesTokenCount".freeze
    THOUGHTS_TOKEN_COUNT             = "thoughtsTokenCount".freeze
    CACHED_CONTENT_TOKEN_COUNT_CAMEL = "cachedContentTokenCount".freeze
    TOTAL_TOKEN_COUNT                = "totalTokenCount".freeze
  end

  module ResponseKeys
    CHOICES       = "choices".freeze
    MESSAGE       = "message".freeze
    CONTENT           = "content".freeze
    REASONING_CONTENT = "reasoning_content".freeze
    FINISH_REASON = "finish_reason".freeze
    LENGTH        = "length".freeze
    ROLE          = "role".freeze
    MODEL         = "model".freeze
  end

  module ProfileKey
    CHAT      = "chat".freeze
    SUMMARIZE = "summarize".freeze
    TRANSLATE = "translate".freeze
    ANALYZE   = "analyze".freeze

    ALL = [ CHAT, SUMMARIZE, TRANSLATE, ANALYZE ].freeze
  end

  module AnalysisType
    SENTIMENT = "sentiment".freeze
    ENTITIES  = "entities".freeze
    KEYWORDS  = "keywords".freeze

    ALL = [ SENTIMENT, ENTITIES, KEYWORDS ].freeze
  end

  module ChatRole
    SYSTEM    = "system".freeze
    USER      = "user".freeze
    ASSISTANT = "assistant".freeze
  end

  module ChatStatus
    QUEUED     = "queued".freeze
    PROCESSING = "processing".freeze
    COMPLETED  = "completed".freeze
    FAILED     = "failed".freeze
    CANCELLED  = "cancelled".freeze

    ALL = [ QUEUED, PROCESSING, COMPLETED, FAILED, CANCELLED ].freeze
    PROCESSING_SET = [ QUEUED, PROCESSING ].freeze
  end

  module RunFeature
    CHAT       = "chat".freeze
    SUMMARIZE  = "summarize".freeze
    TRANSLATE  = "translate".freeze
    ANALYZE    = "analyze".freeze
    TRANSCRIBE = "transcribe".freeze
    OCR        = "ocr".freeze
    TTS        = "tts".freeze

    ALL = [ CHAT, SUMMARIZE, TRANSLATE, ANALYZE, TRANSCRIBE, OCR, TTS ].freeze
    PROFILE_OPTIONAL = [ TRANSCRIBE, OCR, TTS ].freeze
  end


  module RunFlow
    SPEECH_TTS     = "speech_tts".freeze
    SPEECH_STT     = "speech_stt".freeze
    ATTACHMENT_OCR = "attachment_ocr".freeze

    ALL = [ SPEECH_TTS, SPEECH_STT, ATTACHMENT_OCR ].freeze
  end

  module RequestMetadata
    ENDPOINT = "endpoint".freeze
    ROOM_ID  = "room_id".freeze
    LANGUAGE = "language".freeze
    FLOW     = "flow".freeze
  end

  module RunStatus
    PROCESSING = "processing".freeze
    COMPLETED  = "completed".freeze
    FAILED     = "failed".freeze

    ALL = [ PROCESSING, COMPLETED, FAILED ].freeze
  end


  module Defaults
    TEMPERATURE          = 0.7
    MAX_OUTPUT_TOKENS    = 10000
    CONTEXT_MAX_TOKENS   = 8000
    HISTORY_MAX_MESSAGES = 20
    TIMEOUT_SECONDS      = 60
    MESSAGE_MAX_CHARS        = 12_000
    STALE_PROCESSING_TIMEOUT = 2.minutes

    PROFILES = {
      ProfileKey::CHAT => {
        name:                 "Chat".freeze,
        temperature:          TEMPERATURE,
        max_output_tokens:    MAX_OUTPUT_TOKENS,
        context_max_tokens:   16_000,
        history_max_messages: HISTORY_MAX_MESSAGES,
        system_prompt:        nil
      }.freeze,
      ProfileKey::SUMMARIZE => {
        name:                 "Summarize".freeze,
        temperature:          0.5,
        max_output_tokens:    4_000,
        context_max_tokens:   16_000,
        history_max_messages: 1,
        system_prompt:        "Summarize the following text concisely.".freeze
      }.freeze,
      ProfileKey::TRANSLATE => {
        name:                 "Translate".freeze,
        temperature:          0.3,
        max_output_tokens:    2_500,
        context_max_tokens:   MAX_OUTPUT_TOKENS,
        history_max_messages: 1,
        system_prompt:        "Translate the following text to %{language}. Return only the translation.".freeze
      }.freeze,
      ProfileKey::ANALYZE => {
        name:                 "Analyze".freeze,
        temperature:          0.3,
        max_output_tokens:    2_000,
        context_max_tokens:   MAX_OUTPUT_TOKENS,
        history_max_messages: 1,
        system_prompt:        "Analyze the following text and provide concise insights.".freeze
      }.freeze
    }.freeze
  end

  module Filter
    ALL      = "all".freeze
    ACTIVE   = "active".freeze
    INACTIVE = "inactive".freeze

    STATUS_ENABLED = {
      ACTIVE   => true,
      INACTIVE => false
    }.freeze
  end
end
