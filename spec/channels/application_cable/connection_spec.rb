# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:user) { create(:user) }
  let(:token) { jwt_for(user) }

  it "connects with a valid JWT token query parameter" do
    connect "/cable?token=#{token}"
    expect(connection.current_user).to eq(user)
  end

  it "rejects connection when token is missing" do
    expect { connect "/cable" }.to have_rejected_connection
  end

  it "rejects connection when token is invalid" do
    expect { connect "/cable?token=invalid-token" }.to have_rejected_connection
  end

  it "reports unexpected authentication errors to ErrorReporterService" do
    allow(User).to receive(:find).and_raise(StandardError, "db blew up")
    expect(ErrorReporterService).to receive(:report).with(
      an_instance_of(StandardError),
      hash_including(context: hash_including(path: "/cable"))
    )

    expect { connect "/cable?token=#{token}" }.to have_rejected_connection
  end

  it "scopes Current.user during on_error and resets it afterward" do
    connect "/cable?token=#{token}"

    expect(Rails.error).to receive(:report).with(
      an_instance_of(StandardError),
      hash_including(
        handled: true,
        severity: :error,
        context: hash_including(user_id: user.id)
      )
    )

    connection.on_error("socket failure")
    expect(Current.user).to be_nil
  end
end
