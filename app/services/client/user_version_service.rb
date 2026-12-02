# app/services/user_version_service.rb

class Client::UserVersionService
  class << self
    def create(user:, platform:, number:, build_number:)
      record = Client::UserVersion.find_or_initialize_by(user_id: user.id, platform: platform)
      record.number = number
      record.build_number = parse_build_number(build_number)
      record.version = Client::Version.lookup_by_number(number)
      record.last_seen_at = Time.current
      record.save!
      record
    end

    private

    def parse_build_number(value)
      return if value.blank?

      parsed = Integer(value, exception: false)
      parsed if parsed&.positive?
    end
  end
end
