# Payment-owned rows of the shared polymorphic spree_log_entries and
# spree_state_changes tables get their own tables. The originals are left in
# place (still used by Order, Shipment, ...) and their payment rows are copied,
# not moved, so the old tables still read correctly on rollback.
class PartitionPaymentLogEntriesAndStateChanges < ActiveRecord::Migration[5.0]
  PAYMENT_TYPES = %w(Spree::Payment Spree::Refund).freeze

  def up
    create_table :spree_payment_log_entries do |t|
      t.references :source, polymorphic: true, index: true
      t.text :details
      t.timestamps null: true
    end

    create_table :spree_payment_state_changes do |t|
      t.string :name
      t.string :previous_state
      t.references :stateful, polymorphic: true, index: true
      t.references :user, index: true
      t.string :next_state
      t.timestamps null: true
    end

    execute <<-SQL
      INSERT INTO spree_payment_log_entries (source_type, source_id, details, created_at, updated_at)
      SELECT source_type, source_id, details, created_at, updated_at
      FROM spree_log_entries
      WHERE source_type IN (#{quoted_payment_types})
    SQL

    execute <<-SQL
      INSERT INTO spree_payment_state_changes (name, previous_state, stateful_type, stateful_id, user_id, next_state, created_at, updated_at)
      SELECT name, previous_state, stateful_type, stateful_id, user_id, next_state, created_at, updated_at
      FROM spree_state_changes
      WHERE stateful_type IN (#{quoted_payment_types})
    SQL
  end

  def down
    drop_table :spree_payment_state_changes
    drop_table :spree_payment_log_entries
  end

  private

  def quoted_payment_types
    PAYMENT_TYPES.map { |type| connection.quote(type) }.join(', ')
  end
end
