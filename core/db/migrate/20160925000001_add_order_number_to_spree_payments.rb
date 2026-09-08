# Payments reference orders by number so the table can leave the core
# database. order_id is kept (unused by the models) for rollback.
class AddOrderNumberToSpreePayments < ActiveRecord::Migration[5.0]
  def up
    add_column :spree_payments, :order_number, :string, limit: 32
    add_index :spree_payments, :order_number

    execute <<-SQL
      UPDATE spree_payments
      SET order_number = (SELECT number FROM spree_orders WHERE spree_orders.id = spree_payments.order_id)
    SQL

    remove_foreign_key :spree_payments, :spree_orders if foreign_key_exists?(:spree_payments, :spree_orders)
  end

  def down
    remove_index :spree_payments, :order_number
    remove_column :spree_payments, :order_number
  end
end
