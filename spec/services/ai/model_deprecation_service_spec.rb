# frozen_string_literal: true

require "rails_helper"

RSpec.describe Ai::ModelDeprecationService do
  before { SettingService.clear_cache! }
  after { SettingService.clear_cache! }

  describe ".deprecated?" do
    it "identifies statically retired Gemini 2.5 models and persisted deprecated models" do
      expect(described_class.deprecated?("gemini", "gemini-2.5-flash")).to be(true)
      expect(described_class.deprecated?("gemini", "gemini-2.5-pro")).to be(true)
      expect(described_class.deprecated?("gemini", "gemini-3.5-flash-lite")).to be(false)

      described_class.mark_deprecated!(provider: "gemini", model: "gemini-3.5-flash-lite")

      expect(described_class.deprecated?("gemini", "gemini-3.5-flash-lite")).to be(true)
      expect(described_class.deprecated?("openai", "gemini-3.5-flash-lite")).to be(false)
    end
  end

  describe ".next_adjacent_model" do
    it "selects the next adjacent affordable non-heavy active model of the same provider" do
      expect(described_class.next_adjacent_model(provider: "gemini", current_model: "gemini-3.5-flash-lite")).to eq("gemini-3.6-flash")
      expect(described_class.next_adjacent_model(provider: "gemini", current_model: "gemini-2.5-flash")).to eq("gemini-3.1-flash-lite")

      described_class.mark_deprecated!(provider: "gemini", model: "gemini-3.6-flash")
      expect(described_class.next_adjacent_model(provider: "gemini", current_model: "gemini-3.5-flash-lite")).to eq("gemini-3.8-flash")
    end
  end

  describe ".live_transcribe_fallback_candidates" do
    it "orders eligible live transcribe models dynamically by pricing and excludes non-live, preview, or deprecated models" do
      Ai::Price.create!(provider: "gemini", model: "gemini-transcribe-live-1", currency: "usd", input_cost_per_million: 2.50, cached_cost_per_million: 2.50, output_cost_per_million: 15.00)
      Ai::Price.create!(provider: "gemini", model: "gemini-3.5-transcribe-live", currency: "usd", input_cost_per_million: 3.50, cached_cost_per_million: 3.50, output_cost_per_million: 21.00)
      Ai::Price.create!(provider: "gemini", model: "gemini-transcribe-live-preview", currency: "usd", input_cost_per_million: 1.00, cached_cost_per_million: 1.00, output_cost_per_million: 6.00)
      Ai::Price.create!(provider: "gemini", model: "gemini-3.8-flash", currency: "usd", input_cost_per_million: 0.75, cached_cost_per_million: 0.075, output_cost_per_million: 3.75)

      expect(described_class.live_transcribe_fallback_candidates(provider: "gemini", current_model: "gemini-transcribe-live-1")).to eq([ "gemini-3.5-transcribe-live" ])
      expect(described_class.live_transcribe_fallback_candidates(provider: "gemini", current_model: "gemini-3.5-transcribe-live")).to eq([ "gemini-transcribe-live-1" ])

      described_class.mark_deprecated!(provider: "gemini", model: "gemini-3.5-transcribe-live")
      expect(described_class.live_transcribe_fallback_candidates(provider: "gemini", current_model: "gemini-transcribe-live-1")).to eq([])
    end
  end

  describe ".recover!" do
    let!(:super_admin) do
      admin = create(:user)
      role = Iam::Role.find_or_create_by!(name: IamConstants::Role::SUPER_ADMIN) { |r| r.description = "Full access" }
      Iam::UserRole.find_or_create_by!(user: admin, role: role)
      admin
    end

    it "marks model deprecated, updates all matching profiles, hides from config dropdowns, and notifies super admins once" do
      memory_store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(memory_store)

      chat_profile = Ai::Profile.create!(key: AiConstants::ProfileKey::CHAT, name: "Chat", provider: "gemini", model: "gemini-3.5-flash-lite", enabled: true)
      summarize_profile = Ai::Profile.create!(key: AiConstants::ProfileKey::SUMMARIZE, name: "Summarize", provider: "gemini", model: "gemini-3.5-flash-lite", enabled: true)
      Ai::Price.create!(provider: "gemini", model: "gemini-3.5-flash-lite", currency: "usd", input_cost_per_million: 0.30, cached_cost_per_million: 0.03, output_cost_per_million: 2.50)

      allow(NotificationService::Center).to receive(:ai_model_deprecated)

      replacement = described_class.recover!(
        profile: chat_profile,
        failed_model: "gemini-3.5-flash-lite",
        raw_error: "models/gemini-3.5-flash-lite is no longer available"
      )

      expect(replacement).to eq("gemini-3.6-flash")
      expect(chat_profile.reload.model).to eq("gemini-3.6-flash")
      expect(summarize_profile.reload.model).to eq("gemini-3.6-flash")
      expect(Ai::Price.kept.find_by(provider: "gemini", model: "gemini-3.5-flash-lite")).to be_nil

      gemini_config = Ai::ProfileService.config[:providers].find { |p| p[:key] == "gemini" }
      model_names = gemini_config[:models].map { |m| m[:model] }
      expect(model_names).not_to include("gemini-3.5-flash-lite")
      expect(model_names).not_to include("gemini-2.5-flash")
      expect(model_names).to include("gemini-3.6-flash")

      expect(NotificationService::Center).to have_received(:ai_model_deprecated).with(
        super_admin,
        profile: chat_profile,
        provider: "gemini",
        deprecated_model: "gemini-3.5-flash-lite",
        replacement_model: "gemini-3.6-flash",
        raw_error: "models/gemini-3.5-flash-lite is no longer available"
      ).once
    end
  end
end
