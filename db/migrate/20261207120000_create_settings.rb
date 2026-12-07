# frozen_string_literal: true

class CreateSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :settings, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.string :key, null: false
      t.string :category, null: false
      t.string :label, null: false
      t.text :description, null: false
      t.string :value_type, null: false
      t.text :value
      t.text :default_value
      t.jsonb :allowed_values, null: false, default: []
      t.boolean :is_public, null: false, default: false

      t.datetime :discarded_at
      t.uuid :created_by_id
      t.uuid :updated_by_id
      t.uuid :discarded_by_id
      t.datetime :undiscarded_at
      t.uuid :undiscarded_by_id

      t.timestamps
    end

    add_index :settings, :key, unique: true
    add_index :settings, :category
    add_index :settings, :is_public
    add_index :settings, :discarded_at

    add_foreign_key :settings, :users, column: :created_by_id
    add_foreign_key :settings, :users, column: :updated_by_id
    add_foreign_key :settings, :users, column: :discarded_by_id
    add_foreign_key :settings, :users, column: :undiscarded_by_id
  end
end
