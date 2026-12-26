# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationCable::Channel, type: :channel do
  let(:user) { create(:user) }

  let(:channel_class) do
    Class.new(described_class) do
      attr_reader :unsubscribed_user

      def self.name
        "ApplicationCable::TestChannel"
      end

      def boom
        raise StandardError, "channel blew up"
      end

      private

      def unsubscribed
        @unsubscribed_user = Current.user
      end
    end
  end

  before do
    stub_connection current_user: user
  end

  it "scopes Current.user during unsubscribe_from_channel and resets it afterward" do
    channel = channel_class.new(connection, "test_channel")

    channel.unsubscribe_from_channel

    expect(channel.unsubscribed_user).to eq(user)
    expect(Current.user).to be_nil
  end

  it "rescues StandardError, reports it with Current.user scoped, and resets Current.user afterward" do
    channel = channel_class.new(connection, "test_channel")
    reported_user = nil

    expect(ErrorReporterService).to receive(:report) do |exception, context:|
      reported_user = Current.user
      expect(exception).to be_a(StandardError)
      expect(exception.message).to eq("channel blew up")
      expect(context).to eq(channel: "ApplicationCable::TestChannel")
    end

    channel.perform_action("action" => "boom")

    expect(reported_user).to eq(user)
    expect(Current.user).to be_nil
  end
end
