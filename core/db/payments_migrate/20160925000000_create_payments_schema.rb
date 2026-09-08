# Schema for the standalone Payments database (Step 4 of the extraction).
#
# Runs against the connection configured by PAYMENTS_DATABASE_URL /
# "<env>_payments" (see Spree::Payments::Record), e.g.
#   bin/rails payments:db:migrate
#
# Table and column definitions are the end state of the core migrations for
# these tables (20120831092320 through 20160718205859), with the changes the
# extraction introduced: spree_payments.order_number replaces order_id, and the
# payment-owned partitions of spree_log_entries / spree_state_changes.
class CreatePaymentsSchema < ActiveRecord::Migration[5.0]
  def change
    create_table :spree_payment_methods do |t|
      t.string :type
      t.string :name
      t.text :description
      t.boolean :active, default: true
      t.datetime :deleted_at
      t.timestamps null: true
      t.boolean :auto_capture
      t.text :preferences
      t.string :preference_source
      t.integer :position, default: 0
    end
    add_index :spree_payment_methods, [:id, :type]

    create_table :spree_store_payment_methods do |t|
      t.references :store, null: false, index: true
      t.references :payment_method, null: false, index: true
      t.timestamps null: false
    end

    create_table :spree_credit_cards do |t|
      t.string :month
      t.string :year
      t.string :cc_type
      t.string :last_digits
      t.string :gateway_customer_profile_id
      t.string :gateway_payment_profile_id
      t.timestamps null: true
      t.string :name
      t.integer :user_id
      t.integer :payment_method_id
      t.boolean :default, null: false, default: false
      t.integer :address_id
    end
    add_index :spree_credit_cards, :user_id
    add_index :spree_credit_cards, :payment_method_id
    add_index :spree_credit_cards, :address_id

    create_table :spree_payments do |t|
      t.decimal :amount, precision: 10, scale: 2, default: 0.0, null: false
      t.string :order_number, limit: 32
      t.references :source, polymorphic: true
      t.references :payment_method
      t.string :state
      t.string :response_code
      t.string :avs_response
      t.timestamps null: true
      t.string :number
      t.string :cvv_response_code
      t.string :cvv_response_message
    end
    add_index :spree_payments, :order_number
    add_index :spree_payments, :payment_method_id
    add_index :spree_payments, [:source_id, :source_type]

    create_table :spree_payment_capture_events do |t|
      t.decimal :amount, precision: 10, scale: 2, default: 0.0
      t.integer :payment_id
      t.timestamps null: true
    end
    add_index :spree_payment_capture_events, :payment_id

    create_table :spree_refund_reasons do |t|
      t.string :name
      t.boolean :active, default: true
      t.boolean :mutable, default: true
      t.timestamps null: true
      t.string :code
    end

    create_table :spree_refunds do |t|
      t.integer :payment_id
      t.decimal :amount, precision: 10, scale: 2, default: 0.0, null: false
      t.string :transaction_id
      t.timestamps null: true
      t.integer :refund_reason_id
      t.integer :reimbursement_id
    end
    add_index :spree_refunds, :refund_reason_id, name: 'index_refunds_on_refund_reason_id'
    add_index :spree_refunds, :payment_id
    add_index :spree_refunds, :reimbursement_id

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

    create_table :spree_payment_events do |t|
      t.string :name, null: false
      t.text :payload
      t.datetime :published_at
      t.timestamps null: false
    end
    add_index :spree_payment_events, :published_at
  end
end
