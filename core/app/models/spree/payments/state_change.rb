module Spree
  module Payments
    # State transition history of payments. Partitioned out of the shared
    # `spree_state_changes` table so it can move with the payments context.
    class StateChange < Spree::Payments::Record
      self.table_name = 'spree_payment_state_changes'

      belongs_to :stateful, polymorphic: true
      belongs_to :user

      def <=>(other)
        created_at <=> other.created_at
      end
    end
  end
end
