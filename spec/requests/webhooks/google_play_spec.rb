# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Google Play RTDN webhooks", type: :request do
  let(:oidc_keys) { build_google_oidc_keys }
  let(:google_provider) { Payment::Providers::Client.for_provider(PaymentConstants::Provider::GOOGLE_PLAY) }
  let(:message_id) { "pubsub-msg-#{SecureRandom.hex(6)}" }
  let(:rtdn_body) do
    {
      version: "1.0",
      packageName: AppConfig::GOOGLE_PLAY_PACKAGE_NAME,
      eventTimeMillis: (Time.current.to_i * 1000).to_s,
      subscriptionNotification: {
        version: "1.0",
        notificationType: 2,
        purchaseToken: "play_sub_token_123",
        subscriptionId: "com.rexone.pro.monthly"
      }
    }
  end
  let(:payload) do
    {
      message: {
        data: Base64.strict_encode64(rtdn_body.to_json),
        messageId: message_id,
        publishTime: Time.current.iso8601
      },
      subscription: "projects/example/subscriptions/play-rtdn"
    }.to_json
  end
  let(:bearer_token) { sign_google_oidc_jwt(keys: oidc_keys) }
  let(:headers) do
    {
      "CONTENT_TYPE" => "application/json",
      "Authorization" => "Bearer #{bearer_token}"
    }
  end

  before do
    Payment::Providers::Client.reset_providers!
    allow(google_provider).to receive(:fetch_google_oidc_jwks!).and_return(oidc_keys[:jwks])
  end

  after do
    Payment::Providers::Client.reset_providers!
  end

  it "verifies OIDC Bearer JWT, persists, and queues a supported RTDN event" do
    expect do
      post "/webhooks/google_play", params: payload, headers: headers
    end.to change(Payment::WebhookEvent, :count).by(1).and have_enqueued_job(Payment::ProcessWebhookJob)

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body).to include(
      "received" => true,
      "event_id" => message_id,
      "status" => "queued"
    )

    event = Payment::WebhookEvent.find_by!(provider_event_id: message_id)
    expect(event.provider).to eq(PaymentConstants::Provider::GOOGLE_PLAY)
    expect(event.event_type).to eq(PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RENEWED)
  end

  it "does not requeue an already processed duplicate message" do
    create(
      :payment_webhook_event,
      provider: PaymentConstants::Provider::GOOGLE_PLAY,
      provider_event_id: message_id,
      event_type: PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RENEWED,
      status: "processed",
      processed_at: Time.current
    )

    post "/webhooks/google_play", params: payload, headers: headers

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body)["status"]).to eq("already_processed")
    expect(Payment::ProcessWebhookJob).not_to have_been_enqueued
  end

  it "returns bad request when Authorization Bearer JWT is missing or forged" do
    post "/webhooks/google_play", params: payload, headers: { "CONTENT_TYPE" => "application/json" }

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)).to include(
      "received" => false,
      "error" => MessageService::Payment.t(MessageService::Payment::INVALID_GOOGLE_PLAY_SIGNATURE)
    )
  end

  it "returns bad request when RTDN packageName does not match configured package" do
    wrong_pkg_payload = {
      message: {
        data: Base64.strict_encode64(rtdn_body.merge(packageName: "com.attacker.app").to_json),
        messageId: "wrong-pkg-msg"
      }
    }.to_json

    post "/webhooks/google_play", params: wrong_pkg_payload, headers: headers

    expect(response).to have_http_status(:bad_request)
    expect(JSON.parse(response.body)["received"]).to be(false)
  end

  it "returns service unavailable when enqueueing fails" do
    allow(Payment::ProcessWebhookJob).to receive(:perform_later).and_raise(SolidQueue::Job::EnqueueError.new("queue down"))

    post "/webhooks/google_play", params: payload, headers: headers

    expect(response).to have_http_status(:service_unavailable)
    expect(Payment::WebhookEvent.find_by(provider_event_id: message_id)).to be_present
  end
end
