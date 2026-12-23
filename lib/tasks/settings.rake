# frozen_string_literal: true

namespace :settings do
  desc "Idempotently sync default settings from SettingConstants::REGISTRY"
  task sync: :environment do
    next unless Setting.table_exists?

    count = SettingService.sync_defaults!
    puts "[settings:sync] Synced #{count} settings."
  end
end
