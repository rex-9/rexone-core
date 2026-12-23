# frozen_string_literal: true

require "rails_helper"

RSpec.describe SettingService do
  before { described_class.clear_cache! }
  after { described_class.clear_cache! }

  describe ".sync_defaults!" do
    it "populates the full registry, prunes obsolete keys, and preserves operator-customized values on re-sync" do
      obsolete = create(:setting, key: "storage.obsolete_key", category: SettingConstants::Category::GENERAL, value: "x", default_value: "x")

      expect(described_class.sync_defaults!).to eq(SettingConstants::REGISTRY.size)
      expect(Setting.find_by(id: obsolete.id)).to be_nil

      setting = Setting.find_by!(key: SettingConstants::Keys::AI_DEFAULT_PROVIDER)
      setting.update!(value: "gemini")

      expect(described_class.sync_defaults!).to eq(SettingConstants::REGISTRY.size)
      expect(setting.reload.value).to eq("gemini")
    end
  end

  describe ".get" do
    it "falls back to REGISTRY_BY_KEY when the database row does not exist" do
      expect(
        described_class.get(SettingConstants::Keys::AI_DEFAULT_PROVIDER)
      ).to eq("deepseek")
    end

    it "returns DB value and caches reads until invalidated" do
      memory_store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(memory_store)

      setting = create(:setting, :integer_setting, key: "media.video_crf", value: "21", default_value: "23")

      expect(described_class.get("media.video_crf")).to eq(21)

      # Direct SQL update bypasses callbacks to prove value comes from cache before clear_cache!
      Setting.where(id: setting.id).update_all(value: "18")
      expect(described_class.get("media.video_crf")).to eq(21)

      described_class.clear_cache!
      expect(described_class.get("media.video_crf")).to eq(18)
    end
  end

  describe ".public_map" do
    it "returns only settings marked is_public: true with typed values" do
      create(:setting, :public_setting, key: "store.ios_url", value_type: SettingConstants::ValueType::URL, value: "https://apps.apple.com/app/test", default_value: "")
      create(:setting, key: "email.from_address", value: "secret@example.com", default_value: "secret@example.com", is_public: false)

      result = described_class.public_map

      expect(result).to eq("store.ios_url" => "https://apps.apple.com/app/test")
    end
  end

  describe ".update! and .reset!" do
    it "normalizes boolean values, clears cache once via after_commit, and resets to default_value" do
      setting = create(:setting, :boolean_setting, key: "ai.streaming_enabled", value: "false", default_value: "false")
      allow(described_class).to receive(:clear_cache!).and_call_original

      described_class.update!(setting, value: true)

      expect(setting.reload.value).to eq("true")
      expect(setting.typed_value).to be(true)
      expect(described_class).to have_received(:clear_cache!).once

      described_class.reset!(setting)

      expect(setting.reload.value).to eq("false")
      expect(setting.customized?).to be(false)
    end
  end

  describe ".integration_statuses" do
    it "reports active and configured server environment secrets without exposing secret values" do
      create(:setting, key: SettingConstants::Keys::AI_DEFAULT_PROVIDER, category: SettingConstants::Category::AI, value: "deepseek", default_value: "deepseek")
      stub_const("AppConfig::DEEPSEEK_API_KEY", "sk-test-123")
      stub_const("AppConfig::ANTHROPIC_API_KEY", "")

      statuses = described_class.integration_statuses
      deepseek = statuses.find { |item| item[:key] == "ai.deepseek" }
      anthropic = statuses.find { |item| item[:key] == "ai.anthropic" }

      expect(deepseek[:active]).to be(true)
      expect(deepseek[:configured]).to be(true)
      expect(deepseek[:missing_env_keys]).to eq([])
      expect(anthropic[:active]).to be(false)
      expect(anthropic[:configured]).to be(false)
      expect(anthropic[:missing_env_keys]).to eq([ "ANTHROPIC_API_KEY" ])
      expect(anthropic[:setting_keys]).to include(SettingConstants::Keys::AI_ANTHROPIC_BASE_URL, SettingConstants::Keys::AI_ANTHROPIC_MODEL)

      app_store = statuses.find { |item| item[:key] == "payment.app_store" }
      google_play = statuses.find { |item| item[:key] == "payment.google_play" }
      expect(app_store[:setting_keys]).to contain_exactly(SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED)
      expect(google_play[:setting_keys]).to contain_exactly(SettingConstants::Keys::PAYMENT_IAP_ANDROID_ENABLED)
      expect(SettingConstants::REGISTRY_BY_KEY).not_to have_key("payment.iap_enforce_on_ios")
    end
  end
end
