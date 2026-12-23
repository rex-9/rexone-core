# frozen_string_literal: true

class AddConsumableToPaymentProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :payment_products, :consumable, :boolean, default: false, null: false
  end
end
