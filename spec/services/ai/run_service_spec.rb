# frozen_string_literal: true

require "rails_helper"

RSpec.describe Ai::RunService do
  let(:user) { create(:user) }
  let!(:profile) { Ai::ProfileService.resolve!(AiConstants::ProfileKey::CHAT) }

  describe ".execute_chat" do
    it "records an Ai::Run and updates telemetry on completion" do
      fake_response = {
        "id" => "run-123",
        "choices" => [ { "message" => { "content" => "Hello from AI!" } } ],
        "usage" => { "prompt_tokens" => 15, "completion_tokens" => 8, "total_tokens" => 23 }
      }
      allow(Ai::Providers::Client).to receive(:chat).and_return(fake_response)

      result = described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Hi" } ]
      )

      expect(result).to eq(fake_response)

      run = Ai::Run.last
      expect(run.user).to eq(user)
      expect(run.profile).to eq(profile)
      expect(run.status).to eq(AiConstants::RunStatus::COMPLETED)
      expect(run.output_chars).to eq("Hello from AI!".length)
      expect(run.prompt_tokens).to eq(15)
      expect(run.completion_tokens).to eq(8)
      expect(run.total_tokens).to eq(23)
      expect(run.cost).to be >= 0
      expect(run.latency_ms).to be >= 0
    end

    it "records failure telemetry when LLM returns error" do
      allow(Ai::Providers::Client).to receive(:chat).and_return({
        error: "AI service is temporarily unavailable",
        http_status: 429,
        raw_error: "API rate limit exceeded",
        deprecated_model: false
      })

      described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Hi" } ]
      )

      run = Ai::Run.last
      expect(run.status).to eq(AiConstants::RunStatus::FAILED)
      expect(run.error).to eq("AI service is temporarily unavailable")
      expect(run.metadata.http_status).to eq(429)
      expect(run.metadata.provider_error).to eq("API rate limit exceeded")
    end

    it "auto-migrates deprecated model to an adjacent affordable model and retries transparently" do
      profile.update!(provider: "gemini", model: "gemini-3.5-flash-lite")
      super_admin = create(:user)
      role = Iam::Role.find_or_create_by!(name: IamConstants::Role::SUPER_ADMIN) { |r| r.description = "Full access" }
      Iam::UserRole.find_or_create_by!(user: super_admin, role: role)
      allow(NotificationService::Center).to receive(:ai_model_deprecated)

      call_models = []
      allow(Ai::Providers::Client).to receive(:chat) do |kwargs|
        call_models << kwargs[:model]
        if kwargs[:model] == "gemini-3.5-flash-lite"
          {
            error: "AI service is temporarily unavailable",
            http_status: 404,
            raw_error: "models/gemini-3.5-flash-lite is not found for API version v1beta",
            deprecated_model: true
          }
        else
          {
            "choices" => [ { "message" => { "content" => "Recovered transparently!" } } ],
            "usage" => { "prompt_tokens" => 12, "completion_tokens" => 6, "total_tokens" => 18 }
          }
        end
      end

      result = described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Hi" } ]
      )

      expect(result[:error]).to be_nil
      expect(result.dig("choices", 0, "message", "content")).to eq("Recovered transparently!")
      expect(call_models).to eq([ "gemini-3.5-flash-lite", "gemini-3.6-flash" ])
      expect(profile.reload.model).to eq("gemini-3.6-flash")
      expect(Ai::Run.last.status).to eq(AiConstants::RunStatus::COMPLETED)
      expect(Ai::Run.last.model).to eq("gemini-3.6-flash")
      expect(NotificationService::Center).to have_received(:ai_model_deprecated).once
    end
  end

  describe "usage normalization" do
    it "handles Anthropic cache read/creation without double subtraction" do
      profile.update!(provider: AiConstants::Provider::ANTHROPIC, model: "claude-sonnet-4-6")
      allow(Ai::Providers::Client).to receive(:chat).and_return(
        {
          "choices" => [ { "message" => { "content" => "Done." } } ],
          "usage" => {
            "input_tokens" => 20_000,
            "cache_read_input_tokens" => 50_000,
            "cache_creation_input_tokens" => 30_000,
            "output_tokens" => 10_000
          }
        }
      )

      described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Summarize" } ]
      )

      run = Ai::Run.last
      expect(run.prompt_tokens).to eq(100_000)
      expect(run.completion_tokens).to eq(10_000)
      expect(run.metadata.cached_tokens).to eq(50_000)
      expect(run.cost).to be_within(0.000001).of(0.3375)
    end

    it "counts Gemini native thoughtsTokenCount and OpenAI reasoning_tokens" do
      profile.update!(provider: AiConstants::Provider::GEMINI, model: "gemini-3.8-flash")
      allow(Ai::Providers::Client).to receive(:chat).and_return(
        {
          "choices" => [ { "message" => { "content" => "Thoughtful." } } ],
          "usage" => {
            "promptTokenCount" => 10_000,
            "candidatesTokenCount" => 1_000,
            "thoughtsTokenCount" => 500
          }
        }
      )

      described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Think" } ]
      )

      run = Ai::Run.last
      expect(run.completion_tokens).to eq(1_500)
      expect(run.total_tokens).to eq(11_500)
      expect(run.cost).to be_within(0.000001).of(0.013125)
    end

    it "captures DeepSeek top-level prompt_cache_hit_tokens" do
      profile.update!(provider: AiConstants::Provider::DEEPSEEK, model: "deepseek-v4-flash")
      allow(Ai::Providers::Client).to receive(:chat).and_return(
        {
          "choices" => [ { "message" => { "content" => "Cached answer." } } ],
          "usage" => {
            "prompt_tokens" => 100_000,
            "prompt_cache_hit_tokens" => 80_000,
            "completion_tokens" => 10_000,
            "total_tokens" => 110_000
          }
        }
      )

      described_class.execute_chat(
        user: user,
        feature: AiConstants::RunFeature::CHAT,
        profile_key: profile.key,
        messages: [ { role: "user", content: "Cache test" } ]
      )

      run = Ai::Run.last
      expect(run.metadata.cached_tokens).to eq(80_000)
      expect(run.cost).to be_within(0.000001).of(0.01848)
    end
  end

  describe ".list" do
    it "filters runs by feature, status, and user" do
      run1 = create(:ai_run, user: user, feature: AiConstants::RunFeature::CHAT, status: AiConstants::RunStatus::COMPLETED)
      run2 = create(:ai_run, user: user, feature: AiConstants::RunFeature::SUMMARIZE, status: AiConstants::RunStatus::FAILED)

      expect(described_class.list(feature: AiConstants::RunFeature::CHAT)).to include(run1)
      expect(described_class.list(feature: AiConstants::RunFeature::CHAT)).not_to include(run2)
      expect(described_class.list(status: AiConstants::RunStatus::FAILED)).to include(run2)
    end
  end
end
