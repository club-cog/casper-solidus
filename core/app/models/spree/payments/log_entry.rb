module Spree
  module Payments
    # Gateway response log for payments and refunds. Partitioned out of the
    # shared `spree_log_entries` table so it can move with the payments
    # context; `source` is a `Spree::Payment` or a `Spree::Refund`.
    class LogEntry < Spree::Payments::Record
      self.table_name = 'spree_payment_log_entries'

      belongs_to :source, polymorphic: true

      # If a payment fails, we want to make sure we keep the record of it failing
      after_rollback :save_anyway

      def save_anyway
        self.class.create!(source: source, details: details)
      end

      def parsed_details
        @details ||= YAML.load(details)
      end
    end
  end
end
