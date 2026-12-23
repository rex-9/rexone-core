# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Apple App Store webhooks", type: :request do
  let(:apple_chain) { build_apple_jws_chain }
  let(:app_store_provider) { Payment::Providers::Client.for_provider(PaymentConstants::Provider::APP_STORE) }
  let(:notification_uuid) { SecureRandom.uuid }
  let(:signed_payload) do
    sign_apple_jws(
      {
        notificationUUID: notification_uuid,
        notificationType: PaymentConstants::AppStoreNotificationType::DID_RENEW,
        subtype: PaymentConstants::AppStoreSubtype::BILLING_RECOVERY,
        data: {
          bundleId: AppConfig::APPLE_APP_STORE_BUNDLE_ID,
          environment: "Sandbox"
        }
      },
      chain: apple_chain
    )
  end
  let(:payload) { { signedPayload: signed_payload }.to_json }

  before do
    Payment::Providers::Client.reset_providers!
    allow(app_store_provider).to receive(:trusted_root_certificates).and_return([ apple_chain[:root_cert] ])
  end

  after do
    Payment::Providers::Client.reset_providers!
  end

  it "verifies the JWS signature, persists, and queues a supported notification" do
    expect do
      post "/webhooks/app_store", params: payload, headers: { "CONTENT_TYPE" => "application/json" }
    end.to change(Payment::WebhookEvent, :count).by(1).and have_enqueued_job(Payment::ProcessWebhookJob)

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body).to include(
      "received" => true,
      "event_id" => notification_uuid,
      "status" => "queued"
    )

    event = Payment::WebhookEvent.find_by!(provider_event_id: notification_uuid)
    expect(event.provider).to eq(PaymentConstants::Provider::APP_STORE)
    expect(event.event_type).to eq(PaymentConstants::AppStoreNotificationType::DID_RENEW)
  end

  it "does not requeue an already processed duplicate notification" do
    create(
      :payment_webhook_event,
      provider: PaymentConstants::Provider::APP_STORE,
      provider_event_id: notification_uuid,
      event_type: PaymentConstants::AppStoreNotificationType::DID_RENEW,
      status: "processed",
      processed_at: Time.current
    )

    post "/webhooks/app_store", params: payload, headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)["status"]).to eq("already_processed")
    expect(Payment::ProcessWebhookJob).not_to have_been_enqueued
  end

  it "returns bad request for an invalid or forged JWS signature" do
    forged_payload = { signedPayload: "invalid.jws.signature" }.to_json

    post "/webhooks/app_store", params: forged_payload, headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)).to include(
      "received" => false,
      "error" => MessageService::Payment.t(MessageService::Payment::INVALID_APP_STORE_SIGNATURE)
    )
  end

  it "returns bad request when bundleId does not match configured bundle ID" do
    wrong_bundle = sign_apple_jws(
      {
        notificationUUID: SecureRandom.uuid,
        notificationType: PaymentConstants::AppStoreNotificationType::SUBSCRIBED,
        data: { bundleId: "com.attacker.otherapp", environment: "Sandbox" }
      },
      chain: apple_chain
    )

    post "/webhooks/app_store", params: { signedPayload: wrong_bundle }.to_json, headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)["received"]).to be(false)
  end

  it "returns service unavailable when enqueueing fails" do
    allow(Payment::ProcessWebhookJob).to receive(:perform_later).and_raise(SolidQueue::Job::EnqueueError.new("queue down"))

    post "/webhooks/app_store", params: payload, headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:service_unavailable)
    expect(Payment::WebhookEvent.find_by(provider_event_id: notification_uuid)).to be_present
  end
end
