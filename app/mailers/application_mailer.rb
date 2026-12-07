class ApplicationMailer < ActionMailer::Base
  default from: -> { SettingService.get(SettingConstants::Keys::EMAIL_FROM_ADDRESS) }
  layout "mailer"
end
