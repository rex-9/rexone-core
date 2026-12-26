# app/models/current.rb

class Current < ActiveSupport::CurrentAttributes
  attribute :user, :timezone
end
