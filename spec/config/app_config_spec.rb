# frozen_string_literal: true

require "rails_helper"

RSpec.describe AppConfig do
  describe "brand single source of truth" do
    it "defines APP_NAME and APP_SLUG and derives runtime brand constants from them" do
      expect(described_class::APP_NAME).to eq("RexOne")
      expect(described_class::APP_SLUG).to eq("rexone")
      expect(described_class::APP_DEEP_LINK_SCHEME).to eq(described_class::APP_SLUG)
      expect(DesignConstants::Brand::NAME).to eq(described_class::APP_NAME)
      expect(DesignConstants::Brand::ADMIN_TITLE).to eq("#{described_class::APP_NAME} Admin")
      expect(DesignConstants::Brand::EMAIL_BADGE_PRIMARY).to eq("REX")
      expect(DesignConstants::Brand::EMAIL_BADGE_SECONDARY).to eq("ONE")
      expect(DesignConstants::Brand::COPYRIGHT_OWNER).to eq("#{described_class::APP_NAME} Ecosystem")
      expect(SpeechConstants::Live::SYSTEM_NAME).to eq("#{described_class::APP_SLUG}-core")
      expect(SpeechConstants::Tts::AZURE_USER_AGENT).to eq("#{described_class::APP_SLUG}-core")
      expect(SettingConstants::REGISTRY_BY_KEY[SettingConstants::Keys::EMAIL_FROM_ADDRESS][:default_value]).to eq("support@#{described_class::SMTP_DOMAIN}")
    end
  end

  describe ".brand_wordmark_parts" do
    it "splits multi-word, CamelCase, and single-word brand names cleanly" do
      expect(described_class.brand_wordmark_parts).to eq([ "Rex", "One" ])
      expect(described_class.brand_wordmark_parts("RexOne")).to eq([ "Rex", "One" ])
      expect(described_class.brand_wordmark_parts("Atomic Note")).to eq([ "Atomic", "Note" ])
      expect(described_class.brand_wordmark_parts("Pulse Flow Pro")).to eq([ "Pulse", "Flow Pro" ])
      expect(described_class.brand_wordmark_parts("AtomicNote")).to eq([ "Atomic", "Note" ])
      expect(described_class.brand_wordmark_parts("Nova")).to eq([ "Nova", "" ])
      expect(described_class.brand_wordmark_parts("  ")).to eq([ "", "" ])
    end
  end

  describe "MessageService default app_name interpolation" do
    it "interpolates AppConfig::APP_NAME automatically across English and Burmese locales" do
      expect(MessageService::Notification.t("notification.templates.maintenance_notice.body"))
        .to eq("RexOne will be temporarily unavailable during scheduled maintenance.")
      expect(MessageService::Notification.t("notification.templates.feature_update.body", locale: :my))
        .to eq("RexOne လုပ်ဆောင်ချက်အသစ် စတင်သုံးနိုင်ပါပြီ။")

      stub_const("AppConfig::APP_NAME", "Atomic Note")
      expect(MessageService::Notification.t("notification.templates.maintenance_notice.body"))
        .to eq("Atomic Note will be temporarily unavailable during scheduled maintenance.")
      expect(MessageService::Notification.t("notification.templates.feature_update.body"))
        .to eq("A new Atomic Note feature is now available.")
      expect(MessageService::Notification.t("notification.templates.maintenance_notice.body", locale: :my))
        .to eq("စနစ် ပြင်ဆင်နေစဉ် Atomic Note ကို ယာယီသုံး၍ မရနိုင်ပါ။")
      expect(MessageService::Notification.t("notification.templates.feature_update.body", locale: :my))
        .to eq("Atomic Note လုပ်ဆောင်ချက်အသစ် စတင်သုံးနိုင်ပါပြီ။")
    end

    it "keeps non-app_name interpolations and explicit overrides working" do
      expect(MessageService::Notification.t(MessageService::Notification::WELCOME_BODY, name: "Rex"))
        .to eq("Hey Rex, thanks for joining! We're excited to have you.")
      expect(MessageService::Notification.t("notification.templates.feature_update.body", app_name: "CustomBrand"))
        .to eq("A new CustomBrand feature is now available.")
    end
  end

  describe ".client_url" do
    it "preserves http, https, mailto, tel, and deep link URLs without prepending CLIENT_BASE_URL" do
      expect(described_class.client_url("https://example.com/reset")).to eq("https://example.com/reset")
      expect(described_class.client_url("http://localhost:4000/auth")).to eq("http://localhost:4000/auth")
      expect(described_class.client_url("#{AppConfig::APP_DEEP_LINK_SCHEME}://open/home")).to eq("#{AppConfig::APP_DEEP_LINK_SCHEME}://open/home")
      expect(described_class.client_url("mailto:support@example.com")).to eq("mailto:support@example.com")
      expect(described_class.client_url("/dashboard")).to eq("#{AppConfig::CLIENT_BASE_URL.chomp('/')}/dashboard")
    end
  end

  describe ".server_url" do
    it "preserves http, https, mailto, and tel URLs while resolving relative paths" do
      expect(described_class.server_url("https://api.example.com/webhooks")).to eq("https://api.example.com/webhooks")
      expect(described_class.server_url("http://localhost:3000/up")).to eq("http://localhost:3000/up")
      expect(described_class.server_url("/webhooks/stripe")).to eq("#{AppConfig::SERVER_BASE_URL.chomp('/')}/webhooks/stripe")
    end
  end
end
