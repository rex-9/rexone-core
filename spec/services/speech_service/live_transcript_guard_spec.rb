# frozen_string_literal: true

require "rails_helper"

RSpec.describe SpeechService::LiveTranscriptGuard do
  describe ".sanitize_utterance" do
    it "keeps clean mixed English and Burmese utterances intact" do
      result = described_class.sanitize_utterance("Today meeting က အရမ်းကောင်းတယ်")
      expect(result[:dropped]).to be(false)
      expect(result[:poisoned]).to be(false)
      expect(result[:text]).to eq("Today meeting က အရမ်းကောင်းတယ်")
    end

    it "drops utterances dominated by repeated word loops" do
      result = described_class.sanitize_utterance("thank you thank you thank you thank you thank you thank you")
      expect(result[:dropped]).to be(true)
      expect(result[:poisoned]).to be(true)
      expect(result[:text]).to eq("")
    end

    it "strips replacement characters and control bytes" do
      result = described_class.sanitize_utterance("hello\uFFFD\u0007   world")
      expect(result[:text]).to eq("hello world")
    end
  end

  describe "#check_final" do
    it "drops repeated short finals across consecutive turns" do
      guard = described_class.new
      expect(guard.check_final("okay yes")[:dropped]).to be(false)
      expect(guard.check_final("okay yes")[:dropped]).to be(false)
      expect(guard.check_final("okay yes")[:dropped]).to be(true)
    end
  end
end
