# app/models/concerns/auditable.rb

module Auditable
  extend ActiveSupport::Concern

  included do
    belongs_to :creator,
               class_name: "User",
               foreign_key: :created_by_id,
               optional: true

    belongs_to :updater,
               class_name: "User",
               foreign_key: :updated_by_id,
               optional: true

    belongs_to :discarder,
               class_name: "User",
               foreign_key: :discarded_by_id,
               optional: true

    belongs_to :undiscarder,
               class_name: "User",
               foreign_key: :undiscarded_by_id,
               optional: true

    before_create :audit_create
    before_update :audit_update

    before_discard :audit_discard
    before_undiscard :audit_undiscard
  end

  private

  def audit_create
    return unless Current.user.present?

    self.created_by_id ||= Current.user.id
    self.updated_by_id ||= Current.user.id
  end

  def audit_update
    self.updated_by_id = Current.user.id if Current.user.present?
  end

  def audit_discard
    return unless Current.user.present?

    self.discarded_by_id = Current.user.id
    self.discarded_at = Time.current
  end

  def audit_undiscard
    return unless Current.user.present?

    self.undiscarded_by_id = Current.user.id
    self.undiscarded_at = Time.current
  end
end
