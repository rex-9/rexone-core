# frozen_string_literal: true

module Admin
  class Ai::PricesController < Admin::ApplicationController
    def sync
      report = Ai::PriceSyncService.sync_with_report!
      if report[:success]
        redirect_to admin_ai_prices_path,
                    notice: "Synced #{report[:synced_count]} AI prices " \
                            "(created: #{report[:created_count]}, updated: #{report[:updated_count]}, " \
                            "unchanged: #{report[:unchanged_count]}, restored: #{report[:restored_count]}) " \
                            "in #{report[:duration_ms]}ms."
      else
        redirect_to admin_ai_prices_path,
                    alert: "AI price sync failed: #{report[:error]}"
      end
    end
  end
end
