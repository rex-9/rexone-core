# frozen_string_literal: true

# app/models/feedback/metadata.rb
# Deterministic metadata contract for Feedback submissions.
class Feedback
  class Metadata < ApplicationMetadata
    # Client application version active when feedback was submitted.
    attribute :app_version, :string

    # User's language/locale preference (e.g. "en-US", "my-MM").
    attribute :locale, :string

    # Browser or client User-Agent string.
    attribute :user_agent, :string

    # Screen viewport dimensions at time of feedback (e.g. "390x844").
    attribute :viewport, :string
  end
end
