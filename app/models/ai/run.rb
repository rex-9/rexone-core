# frozen_string_literal: true

module Ai
  class Run < ApplicationRecord
    self.table_name = "ai_runs"

    has_metadata Ai::Run::Metadata

    belongs_to :profile, class_name: "Ai::Profile", foreign_key: :ai_profile_id, optional: true
    belongs_to :user
    belongs_to :chat_message, class_name: "Chat::Message", optional: true

    validates :profile, presence: true, unless: :profile_optional?
    validates :feature, presence: true, inclusion: { in: AiConstants::RunFeature::ALL }
    validates :provider, presence: true, inclusion: { in: AiConstants::Provider::ALL + [ AiConstants::Provider::AZURE ] }
    validates :model, presence: true
    validates :status, presence: true, inclusion: { in: AiConstants::RunStatus::ALL }

    private

    def profile_optional?
      AiConstants::RunFeature::PROFILE_OPTIONAL.include?(feature)
    end
  end
end
