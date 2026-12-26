# frozen_string_literal: true

require "rails_helper"

RSpec.describe SolidStackErrorBridge::Subscriber do
  subject(:subscriber) { described_class.new }

  after do
    Thread.current[:solid_stack_error_forwarding] = false
    Thread.current[:rails_error_dashboard_logging] = false
  end

  %w[
    solid_cable
    solid_queue.dispatch
    action_cable.server
    active_job.adapter
  ].each do |infra_source|
    it "forwards handled :warning from #{infra_source} to RED" do
      error = StandardError.new("infra warning")

      expect(RailsErrorDashboard::Commands::LogError).to receive(:call).with(
        error,
        hash_including(source: infra_source)
      )

      subscriber.report(error, handled: true, severity: :warning, context: {}, source: infra_source)
      expect(Thread.current[:solid_stack_error_forwarding]).to be(false)
    end
  end

  it "forwards handled :warning matching an infrastructure backtrace" do
    error = StandardError.new("cable failure")
    error.set_backtrace([ "/gems/solid_cable-3.0.0/lib/solid_cable/listener.rb:12:in `listen'" ])

    expect(RailsErrorDashboard::Commands::LogError).to receive(:call).with(
      error,
      hash_including(source: "solid_stack")
    )

    subscriber.report(error, handled: true, severity: :warning, context: {}, source: nil)
  end

  it "ignores severity :error so it never duplicates ErrorReporterService" do
    expect(RailsErrorDashboard::Commands::LogError).not_to receive(:call)

    subscriber.report(StandardError.new("err"), handled: true, severity: :error, context: {}, source: "solid_cable")
  end

  it "ignores unhandled warnings already captured by RED" do
    expect(RailsErrorDashboard::Commands::LogError).not_to receive(:call)

    subscriber.report(StandardError.new("err"), handled: false, severity: :warning, context: {}, source: "solid_cable")
  end

  it "ignores non-infrastructure warnings" do
    error = StandardError.new("minor warning")
    error.set_backtrace([ "/app/services/custom_service.rb:10:in `call'" ])

    expect(RailsErrorDashboard::Commands::LogError).not_to receive(:call)

    subscriber.report(error, handled: true, severity: :warning, context: {}, source: "some_gem.warning")
  end

  it "skips forwarding when thread-local recursion guards are active" do
    expect(RailsErrorDashboard::Commands::LogError).not_to receive(:call)

    Thread.current[:solid_stack_error_forwarding] = true
    subscriber.report(StandardError.new("loop"), handled: true, severity: :warning, context: {}, source: "solid_cable")

    Thread.current[:solid_stack_error_forwarding] = false
    Thread.current[:rails_error_dashboard_logging] = true
    subscriber.report(StandardError.new("loop"), handled: true, severity: :warning, context: {}, source: "solid_cable")
  end
end
