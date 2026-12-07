# frozen_string_literal: true

require "rails_helper"

RSpec.describe Setting, type: :model do
  describe "validations" do
    subject(:setting) { build(:setting) }

    it "is valid with valid attributes" do
      expect(setting).to be_valid
    end

    it "requires key, label, description, category, and value_type" do
      %i[key label description category value_type].each do |attr|
        record = build(:setting, attr => nil)
        expect(record).not_to be_valid
        expect(record.errors[attr]).to be_present
      end
    end

    it "enforces unique dotted lowercase namespace keys" do
      create(:setting, key: "general.store_ios_url")

      duplicate = build(:setting, key: "general.store_ios_url")
      invalid_format = build(:setting, key: "UPPERCASE_KEY")

      expect(duplicate).not_to be_valid
      expect(invalid_format).not_to be_valid
    end

    it "validates category and value_type inclusion" do
      expect(build(:setting, category: "unknown")).not_to be_valid
      expect(build(:setting, value_type: "json")).not_to be_valid
    end

    it "validates integer values" do
      expect(build(:setting, :integer_setting, value: "120")).to be_valid
      expect(build(:setting, :integer_setting, value: "")).to be_valid
      expect(build(:setting, :integer_setting, value: "abc")).not_to be_valid
      expect(build(:setting, :integer_setting, value: "12.5")).not_to be_valid
    end

    it "validates decimal values" do
      expect(build(:setting, value_type: SettingConstants::ValueType::DECIMAL, value: "3.14")).to be_valid
      expect(build(:setting, value_type: SettingConstants::ValueType::DECIMAL, value: "invalid")).not_to be_valid
    end

    it "validates boolean values" do
      expect(build(:setting, :boolean_setting, value: "true")).to be_valid
      expect(build(:setting, :boolean_setting, value: "false")).to be_valid
      expect(build(:setting, :boolean_setting, value: "yes")).not_to be_valid
    end

    it "validates HTTP/HTTPS URLs when present and allows blank optional URLs" do
      expect(build(:setting, value_type: SettingConstants::ValueType::URL, value: "https://example.com/path")).to be_valid
      expect(build(:setting, value_type: SettingConstants::ValueType::URL, value: "")).to be_valid
      expect(build(:setting, value_type: SettingConstants::ValueType::URL, value: "not a url")).not_to be_valid
      expect(build(:setting, value_type: SettingConstants::ValueType::URL, value: "ftp://example.com")).not_to be_valid
    end

    it "enforces allowed_values when specified" do
      expect(build(:setting, :enum_setting, value: "beta")).to be_valid
      expect(build(:setting, :enum_setting, value: "gamma")).not_to be_valid
    end

    it "enforces required and numeric bounds defined on canonical registry keys" do
      timeout_spec = SettingConstants::REGISTRY_BY_KEY.fetch(SettingConstants::Keys::AUTH_SESSION_TIMEOUT_SECONDS)
      blank_timeout = build(:setting, :integer_setting, key: timeout_spec[:key], value: "", default_value: timeout_spec[:default_value])
      too_low_timeout = build(:setting, :integer_setting, key: timeout_spec[:key], value: "10", default_value: timeout_spec[:default_value])

      expect(blank_timeout).not_to be_valid
      expect(too_low_timeout).not_to be_valid
      expect(build(:setting, :integer_setting, key: timeout_spec[:key], value: "60", default_value: timeout_spec[:default_value])).to be_valid

      crf_spec = SettingConstants::REGISTRY_BY_KEY.fetch(SettingConstants::Keys::MEDIA_VIDEO_CRF)
      expect(build(:setting, :integer_setting, key: crf_spec[:key], value: "52", default_value: crf_spec[:default_value])).not_to be_valid
      expect(build(:setting, :integer_setting, key: crf_spec[:key], value: "-1", default_value: crf_spec[:default_value])).not_to be_valid
      expect(build(:setting, :integer_setting, key: crf_spec[:key], value: "23", default_value: crf_spec[:default_value])).to be_valid
    end
  end

  describe "#typed_value and #customized?" do
    it "casts integer, decimal, boolean, and string values accurately" do
      expect(build(:setting, :integer_setting, value: "90").typed_value).to eq(90)
      expect(build(:setting, :integer_setting, value: "").typed_value).to be_nil
      expect(build(:setting, value_type: SettingConstants::ValueType::DECIMAL, value: "2.5").typed_value).to eq(2.5)
      expect(build(:setting, :boolean_setting, value: "true").typed_value).to be(true)
      expect(build(:setting, :boolean_setting, value: "false").typed_value).to be(false)
      expect(build(:setting, value: "hello").typed_value).to eq("hello")
    end

    it "tracks whether the current value differs from default_value" do
      setting = build(:setting, value: "default_value", default_value: "default_value")
      expect(setting.customized?).to be(false)

      setting.value = "override_value"
      expect(setting.customized?).to be(true)
    end
  end

  describe "scopes" do
    it "filters by category, public flag, and search query" do
      ai_setting = create(:setting, key: "ai.default_provider", category: SettingConstants::Category::AI, label: "Default AI Provider", is_public: false)
      public_store = create(:setting, :public_setting, key: "store.ios_url", category: SettingConstants::Category::GENERAL, label: "iOS Store URL")

      expect(described_class.by_category(SettingConstants::Category::AI)).to eq([ ai_setting ])
      expect(described_class.public_only).to eq([ public_store ])
      expect(described_class.search_query("Store")).to eq([ public_store ])
      expect(described_class.search_query("default_provider")).to eq([ ai_setting ])
    end
  end
end
