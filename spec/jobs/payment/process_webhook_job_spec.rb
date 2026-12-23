require "rails_helper"

RSpec.describe Payment::ProcessWebhookJob, type: :job do
  it "processes a persisted payload with its provider and marks it successful" do
    event = create(:payment_webhook_event)
    allow(Payment::Providers::Client).to receive(:process_webhook)

    described_class.perform_now(event.id)

    expect(Payment::Providers::Client).to have_received(:process_webhook).with(event.payload, provider: event.provider)
    expect(event.reload).to have_attributes(status: "processed", attempt_count: 1, last_error: nil)
  end

  it "routes app_store and google_play webhook events to their respective providers" do
    apple_event = create(
      :payment_webhook_event,
      provider: PaymentConstants::Provider::APP_STORE,
      event_type: PaymentConstants::AppStoreNotificationType::DID_RENEW,
      payload: { "signedPayload" => "jws" }
    )
    play_event = create(
      :payment_webhook_event,
      provider: PaymentConstants::Provider::GOOGLE_PLAY,
      event_type: PaymentConstants::GooglePlayNotificationType::SUBSCRIPTION_RENEWED,
      payload: { "message" => { "data" => "abc" } }
    )
    allow(Payment::Providers::Client).to receive(:process_webhook)

    described_class.perform_now(apple_event.id)
    described_class.perform_now(play_event.id)

    expect(Payment::Providers::Client).to have_received(:process_webhook).with(
      apple_event.payload,
      provider: PaymentConstants::Provider::APP_STORE
    )
    expect(Payment::Providers::Client).to have_received(:process_webhook).with(
      play_event.payload,
      provider: PaymentConstants::Provider::GOOGLE_PLAY
    )
    expect(apple_event.reload).to be_processed
    expect(play_event.reload).to be_processed
  end

  it "is idempotent after successful processing" do
    event = create(:payment_webhook_event, status: "processed", processed_at: Time.current)
    allow(Payment::Providers::Client).to receive(:process_webhook)
    described_class.perform_now(event.id)
    expect(Payment::Providers::Client).not_to have_received(:process_webhook)
  end

  it "records failure and reraises so Active Job can retry" do
    event = create(:payment_webhook_event)
    allow(Payment::Providers::Client).to receive(:process_webhook).and_raise(RuntimeError, "processor failed")

    expect { described_class.perform_now(event.id) }.to raise_error(RuntimeError, "processor failed")
    expect(event.reload).to have_attributes(status: "failed", attempt_count: 1, last_error: "processor failed")
  end

  it "retries transient provider errors without marking webhook failed on intermediate attempts" do
    event = create(:payment_webhook_event)
    allow(Payment::Providers::Client).to receive(:process_webhook).and_raise(Stripe::APIConnectionError, "network blip")

    described_class.perform_now(event.id)

    expect(event.reload.status).to eq("processing")
  end

  it "reraises a missing persisted event" do
    expect { described_class.perform_now(SecureRandom.uuid) }.to raise_error(ActiveRecord::RecordNotFound)
  end
end
