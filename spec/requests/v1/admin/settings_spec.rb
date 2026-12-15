# frozen_string_literal: true

require "rails_helper"

RSpec.describe "V1 Admin Settings API", type: :request do
  let(:admin) { create(:user) }
  let(:token) { jwt_for(admin) }
  let(:headers) { authorization_headers(token) }

  before do
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    grant_admin_role(admin)
    grant_admin_permissions(admin, IamConstants::Resource::SETTINGS, :read, :update)
  end

  describe "GET /v1/admin/settings" do
    it "lists settings with category metadata, filtering, and search" do
      ai_setting = create(:setting, key: "ai.default_provider", category: SettingConstants::Category::AI, label: "Default AI Provider", value: "deepseek", default_value: "deepseek", allowed_values: %w[deepseek gemini])
      create(:setting, key: "media.video_crf", category: SettingConstants::Category::MEDIA, label: "Video CRF", value_type: SettingConstants::ValueType::INTEGER, value: "23", default_value: "23")

      get "/v1/admin/settings", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(2)
      expect(response_meta["categories"]).to eq(SettingConstants::Category::ALL)
      expect(response_meta["integrations"]).to be_an(Array)
      anthropic = response_meta["integrations"].find { |item| item["key"] == "ai.anthropic" }
      expect(anthropic).to include("category" => SettingConstants::Category::AI, "label" => "Anthropic", "active" => false)
      expect(anthropic["missing_env_keys"]).to be_an(Array)
      deepseek = response_meta["integrations"].find { |item| item["key"] == "ai.deepseek" }
      expect(deepseek["active"]).to be(true)

      get "/v1/admin/settings", params: { category: SettingConstants::Category::AI, search: "Provider" }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(1)
      expect(response_data.first["id"]).to eq(ai_setting.id)
      expect(response_data.first.dig("attributes", "allowed_values")).to eq(%w[deepseek gemini])
    end

    it "forbids admins without read permission on settings" do
      unauthorized_admin = create(:user)
      unauthorized_token = jwt_for(unauthorized_admin)
      allow(CacheService).to receive(:read).and_return(unauthorized_token)
      grant_admin_role(unauthorized_admin)

      get "/v1/admin/settings", headers: authorization_headers(unauthorized_token)

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "GET /v1/admin/settings/:id" do
    it "returns setting details and 404 for missing records" do
      setting = create(:setting, key: "speech.azure_region", category: SettingConstants::Category::SPEECH, label: "Azure Speech Region", value: "southeastasia", default_value: "southeastasia")

      get "/v1/admin/settings/#{setting.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.dig("attributes", "key")).to eq("speech.azure_region")

      get "/v1/admin/settings/#{SecureRandom.uuid}", headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PUT /v1/admin/settings/:id" do
    it "updates valid values and rejects invalid values with 422" do
      setting = create(:setting, :integer_setting, key: "media.image_jpeg_quality", category: SettingConstants::Category::MEDIA, value: "82", default_value: "82")

      put "/v1/admin/settings/#{setting.id}", params: { setting: { value: "90" } }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.dig("attributes", "value")).to eq("90")
      expect(response_data.dig("attributes", "typed_value")).to eq(90)
      expect(response_data.dig("attributes", "customized")).to be(true)

      put "/v1/admin/settings/#{setting.id}", params: { setting: { value: "not_an_int" } }, headers: headers

      expect(response).to have_http_status(:unprocessable_content)
      expect(response_status["error"]).to be_present
    end

    it "forbids read-only admins from updating settings" do
      readonly_admin = create(:user)
      readonly_token = jwt_for(readonly_admin)
      allow(CacheService).to receive(:read).and_return(readonly_token)
      grant_admin_role(readonly_admin)
      readonly_role = create(:role, name: "settings_reader_admin")
      read_perm = Iam::Permission.find_or_create_by!(action: "read", resource: IamConstants::Resource::SETTINGS)
      create(:role_permission, role: readonly_role, permission: read_perm)
      create(:user_role, user: readonly_admin, role: readonly_role)

      setting = create(:setting)

      put "/v1/admin/settings/#{setting.id}", params: { setting: { value: "changed" } }, headers: authorization_headers(readonly_token)

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "POST /v1/admin/settings/:id/reset" do
    it "resets a customized setting back to its default_value" do
      setting = create(:setting, key: "ai.default_provider", category: SettingConstants::Category::AI, value: "gemini", default_value: "deepseek", allowed_values: %w[deepseek gemini])

      post "/v1/admin/settings/#{setting.id}/reset", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.dig("attributes", "value")).to eq("deepseek")
      expect(response_data.dig("attributes", "customized")).to be(false)
    end
  end

  describe "POST /v1/admin/settings/sync" do
    it "syncs registry defaults without overwriting customized runtime values" do
      string_entries = SettingConstants::REGISTRY.select do |entry|
        entry[:value_type] == SettingConstants::ValueType::STRING && entry[:allowed_values].blank?
      end
      first_entry = string_entries.first
      second_entry = string_entries.second
      create(
        :setting,
        key: first_entry[:key],
        category: first_entry[:category],
        label: "Outdated Label",
        value_type: first_entry[:value_type],
        value: "custom_override_value",
        default_value: first_entry[:default_value].to_s,
        allowed_values: first_entry[:allowed_values] || []
      )
      create(
        :setting,
        key: second_entry[:key],
        category: second_entry[:category],
        label: second_entry[:label],
        value_type: second_entry[:value_type],
        value: "stale_default",
        default_value: "stale_default",
        allowed_values: second_entry[:allowed_values] || []
      )
      create(:setting, key: "obsolete.removed_key", category: SettingConstants::Category::GENERAL, value: "old", default_value: "old")

      post "/v1/admin/settings/sync", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_meta["synced_count"]).to eq(SettingConstants::REGISTRY.size)
      expect(response_meta["categories"]).to eq(SettingConstants::Category::ALL)
      expect(response_meta["integrations"]).to be_an(Array)
      expect(response_data.size).to eq(SettingConstants::REGISTRY.size)

      preserved = Setting.find_by!(key: first_entry[:key])
      expect(preserved.value).to eq("custom_override_value")
      expect(preserved.label).to eq(first_entry[:label])

      refreshed = Setting.find_by!(key: second_entry[:key])
      expect(refreshed.value).to eq(second_entry[:default_value].to_s)
      expect(Setting.unscoped.find_by(key: "obsolete.removed_key")).to be_nil
    end

    it "forbids read-only admins from syncing default settings" do
      readonly_admin = create(:user)
      readonly_token = jwt_for(readonly_admin)
      allow(CacheService).to receive(:read).and_return(readonly_token)
      grant_admin_role(readonly_admin)
      readonly_role = create(:role, name: "settings_sync_reader_admin")
      read_perm = Iam::Permission.find_or_create_by!(action: "read", resource: IamConstants::Resource::SETTINGS)
      create(:role_permission, role: readonly_role, permission: read_perm)
      create(:user_role, user: readonly_admin, role: readonly_role)

      post "/v1/admin/settings/sync", headers: authorization_headers(readonly_token)

      expect(response).to have_http_status(:forbidden)
    end
  end
end
