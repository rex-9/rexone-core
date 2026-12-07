# app/models/current.rb

class Current < ActiveSupport::CurrentAttributes
  attribute :auditor, :timezone
end
