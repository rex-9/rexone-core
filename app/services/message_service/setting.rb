# frozen_string_literal: true

# app/services/message_service/setting.rb
module MessageService
  class Setting < Base
    FETCHED       = "setting.fetched".freeze
    UPDATED       = "setting.updated".freeze
    RESET         = "setting.reset".freeze
    NOT_FOUND     = "setting.not_found".freeze
    UPDATE_FAILED = "setting.update_failed".freeze
  end
end
