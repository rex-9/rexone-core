# frozen_string_literal: true

require "rails_helper"

RSpec.describe ErrorReporterService do
  it "reports exceptions at severity :error with auto-derived source and metadata packing" do
    error = StandardError.new("boom")

    expect(Rails.error).to receive(:report).with(
      error,
      handled: true,
      severity: :error,
      source: a_string_matching(/\Aspec\.services\.error_reporter_service_spec/),
      context: {
        user_id: "u1",
        metadata: { action: "broadcast", stage: "send" }
      }
    )

    expect(described_class.report(
      error,
      context: { user_id: "u1", action: "broadcast", stage: "send", empty: nil }
    )).to be(true)
  end

  it "merges custom context keys with an existing metadata hash" do
    error = StandardError.new("boom")

    expect(Rails.error).to receive(:report).with(
      error,
      handled: true,
      severity: :error,
      source: a_string_matching(/\Aspec\.services\.error_reporter_service_spec/),
      context: {
        metadata: { existing: "yes", channel: "NotificationChannel" }
      }
    )

    expect(described_class.report(
      error,
      context: { metadata: { existing: "yes" }, channel: "NotificationChannel" }
    )).to be(true)
  end

  it "wraps non-exception values in StandardError" do
    expect(Rails.error).to receive(:report).with(
      an_instance_of(StandardError).and(having_attributes(message: "plain message")),
      handled: true,
      severity: :error,
      source: a_string_matching(/\Aspec\.services\.error_reporter_service_spec/),
      context: {}
    )

    expect(described_class.report("plain message")).to be(true)
  end

  it "never raises when Rails.error.report itself fails" do
    allow(Rails.error).to receive(:report).and_raise(StandardError, "subscriber failed")

    expect(described_class.report(StandardError.new("original"))).to be(false)
  end

  it "auto-attaches user_id from Current.user" do
    actor = Struct.new(:id).new("actor-123")
    error = StandardError.new("scoped failure")

    expect(Rails.error).to receive(:report).with(
      error,
      handled: true,
      severity: :error,
      source: a_string_matching(/\Aspec\.services\.error_reporter_service_spec/),
      context: { user_id: "actor-123" }
    )

    Current.set(user: actor) do
      expect(described_class.report(error)).to be(true)
    end

    expect(Current.user).to be_nil
  end

  it "lets an explicit user_id override Current.user" do
    actor = Struct.new(:id).new("actor-123")
    error = StandardError.new("target failure")

    expect(Rails.error).to receive(:report).with(
      error,
      handled: true,
      severity: :error,
      source: a_string_matching(/\Aspec\.services\.error_reporter_service_spec/),
      context: { user_id: "target-999" }
    )

    Current.set(user: actor) do
      expect(described_class.report(error, context: { user_id: "target-999" })).to be(true)
    end
  end
end
