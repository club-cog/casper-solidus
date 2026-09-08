module Spree
  module Payments
    module Subscribers
      # Like {OrderRecalculation}, but only for orders that are already
      # complete: while an order is still being checked out, non-final payment
      # changes do not affect it.
      class CompletedOrderRecalculation
        def call(event)
          order = Spree::Order.find_by(number: event.order_number)
          order.update! if order && order.completed?
        end
      end
    end
  end
end
