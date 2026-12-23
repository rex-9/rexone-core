# frozen_string_literal: true

require "rails_helper"

RSpec.describe "V1 Public Settings API", type: :request do
  describe "GET /v1/settings/public" do
    it "returns only public settings with typed values without authentication" do
      create(:setting, :public_setting, key: "store.ios_url", value_type: SettingConstants::ValueType::URL, value: "https://apps.apple.com/app/rexone", default_value: "")
      create(:setting, :public_setting, :integer_setting, key: "media.max_image_size_mb", value: "10", default_value: "10")
      create(:setting, key: "email.brevo_base_url", value: "https://api.brevo.com/v3", default_value: "https://api.brevo.com/v3", is_public: false)

      get "/v1/settings/public"

      expect(response).to have_http_status(:ok)
      expect(response_data).to eq(
        "store.ios_url" => "https://apps.apple.com/app/rexone",
        "media.max_image_size_mb" => 10
      )
      expect(response_data).not_to have_key("email.brevo_base_url")
      expect(response_meta.dig("media", "extensions", "image")).to eq(AssetConstants::AssetFormat::IMAGE_EXTENSIONS)
      expect(response_meta.dig("media", "extensions", "audio")).to eq(AssetConstants::AssetFormat::AUDIO_EXTENSIONS)
      expect(response_meta.dig("media", "extensions", "video")).to eq(AssetConstants::AssetFormat::VIDEO_EXTENSIONS)
      expect(response_meta.dig("media", "extensions", "doc")).to eq(AssetConstants::AssetFormat::DOC_EXTENSIONS)
    end

    it "exposes IAP runtime toggle settings after sync_defaults!" do
      SettingService.sync_defaults!

      get "/v1/settings/public"

      expect(response).to have_http_status(:ok)
      expect(response_data).to include(
        SettingConstants::Keys::PAYMENT_IAP_IOS_ENABLED => false,
        SettingConstants::Keys::PAYMENT_IAP_ANDROID_ENABLED => false
      )
      expect(response_data).not_to have_key("payment.iap_enforce_on_ios")
    end
  end
end
