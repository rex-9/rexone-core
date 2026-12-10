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

    ALL = [ DEEPSEEK, GEMINI, OPENAI, ANTHROPIC ].freeze

    GEMINI_MODELS = %w[
      gemini-3.5-flash-lite
      gemini-3.6-flash
      gemini-3.8-flash
      gemini-3.5-flash
      gemini-3.1-flash-lite
      gemini-3.1-pro-preview
    ].freeze

    DEEPSEEK_MODELS = %w[
      deepseek-chat
      deepseek-reasoner
      deepseek-v4-flash
    ].freeze

    FALLBACK_MODELS = {
      GEMINI => %w[
        gemini-3.5-flash-lite
        gemini-3.6-flash
        gemini-3.8-flash
      ].freeze,
      DEEPSEEK => %w[
        deepseek-chat
        deepseek-v4-flash
      ].freeze,
      OPENAI => %w[
        gpt-4o-mini
        gpt-4.1-mini
      ].freeze,
      ANTHROPIC => %w[
        claude-3-5-haiku-latest
        claude-3-5-sonnet-latest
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
        model_key:    SettingConstants::Keys::AI_OPENAI_MODEL
      }.freeze,
      ANTHROPIC => {
        label:        "Anthropic",
        client:       Ai::Providers::Anthropic,
        api_key:      -> { AppConfig::ANTHROPIC_API_KEY },
        base_url_key: SettingConstants::Keys::AI_ANTHROPIC_BASE_URL,
        model_key:    SettingConstants::Keys::AI_ANTHROPIC_MODEL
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
    DEFAULT_CURRENCY = "usd".freeze
    DECIMAL_PRECISION = 6
    PER_MILLION = 1_000_000
    DEFAULT_CACHE_DISCOUNT_RATIO = 0.5
    SYNC_OPEN_TIMEOUT = 5
    SYNC_READ_TIMEOUT = 10

    def self.registry_url
      SettingService.get(SettingConstants::Keys::AI_PRICING_REGISTRY_URL)
    end

    module RegistryKeys
      PROVIDER = "litellm_provider".freeze
      INPUT_COST = "input_cost_per_token".freeze
      CACHED_INPUT_COST = "cache_read_input_token_cost".freeze
      OUTPUT_COST = "output_cost_per_token".freeze
    end
  end

  module UsageKeys
    USAGE                      = "usage".freeze
    PROMPT_TOKENS              = "prompt_tokens".freeze
    COMPLETION_TOKENS          = "completion_tokens".freeze
    TOTAL_TOKENS               = "total_tokens".freeze
    CACHED_TOKENS              = "cached_tokens".freeze
    PROMPT_TOKENS_DETAILS      = "prompt_tokens_details".freeze
    CACHE_READ_INPUT_TOKENS    = "cache_read_input_tokens".freeze
    USAGE_METADATA             = "usage_metadata".freeze
    CACHED_CONTENT_TOKEN_COUNT = "cached_content_token_count".freeze
  end

  module ResponseKeys
    CHOICES       = "choices".freeze
    MESSAGE       = "message".freeze
    CONTENT       = "content".freeze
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

    ALL = [ QUEUED, PROCESSING, COMPLETED, FAILED ].freeze
    PROCESSING_SET = [ QUEUED, PROCESSING ].freeze
  end

  module RunFeature
    CHAT      = "chat".freeze
    SUMMARIZE = "summarize".freeze
    TRANSLATE = "translate".freeze
    ANALYZE   = "analyze".freeze

    ALL = [ CHAT, SUMMARIZE, TRANSLATE, ANALYZE ].freeze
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
    MESSAGE_MAX_CHARS    = 2000

    PROFILES = {
      ProfileKey::CHAT => {
        name:                 "Chat".freeze,
        temperature:          TEMPERATURE,
        max_output_tokens:    MAX_OUTPUT_TOKENS,
        context_max_tokens:   CONTEXT_MAX_TOKENS,
        history_max_messages: HISTORY_MAX_MESSAGES,
        system_prompt:        nil
      }.freeze,
      ProfileKey::SUMMARIZE => {
        name:                 "Summarize".freeze,
        temperature:          0.5,
        max_output_tokens:    500,
        context_max_tokens:   MAX_OUTPUT_TOKENS,
        history_max_messages: 1,
        system_prompt:        "Summarize the following text concisely.".freeze
      }.freeze,
      ProfileKey::TRANSLATE => {
        name:                 "Translate".freeze,
        temperature:          0.3,
        max_output_tokens:    1000,
        context_max_tokens:   MAX_OUTPUT_TOKENS,
        history_max_messages: 1,
        system_prompt:        "Translate the following text to %{language}. Return only the translation.".freeze
      }.freeze,
      ProfileKey::ANALYZE => {
        name:                 "Analyze".freeze,
        temperature:          0.3,
        max_output_tokens:    500,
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
