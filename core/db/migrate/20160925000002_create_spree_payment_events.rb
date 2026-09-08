# Outbox for domain events published by the Payments context.
class CreateSpreePaymentEvents < ActiveRecord::Migration[5.0]
  def change
    create_table :spree_payment_events do |t|
      t.string :name, null: false
      t.text :payload
      t.datetime :published_at
      t.timestamps null: false
    end

    add_index :spree_payment_events, :published_at
  end
end
