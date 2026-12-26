# frozen_string_literal: true

require "rails_helper"

RSpec.describe Notification::DeliverJob, type: :job do
  it "broadcasts socket notifications through SocketService::Client" do
    allow(SocketService::Client).to receive(:broadcast).and_return(true)

    described_class.perform_now(
      channel: :socket,
      payload: {
        user_id: "user-1",
        message: "AI reply ready",
        data: { type: NotificationConstants::NotificationType::CHAT_ROOM_STATUS, room_id: "room-1" }
      }
    )

    expect(SocketService::Client).to have_received(:broadcast).with(
      user_id: "user-1",
      message: "AI reply ready",
      data: { type: NotificationConstants::NotificationType::CHAT_ROOM_STATUS, room_id: "room-1" }
    )
  end

  it "reports broadcast errors to ErrorReporterService inside SocketService::ActionCable" do
    allow(::ActionCable.server).to receive(:broadcast).and_raise(StandardError, "cable down")
    expect(ErrorReporterService).to receive(:report).with(
      an_instance_of(StandardError),
      hash_including(context: hash_including(user_id: "user-1"))
    )

    expect(SocketService::ActionCable.new.broadcast(user_id: "user-1", message: "hello")).to be_nil
  end
end
