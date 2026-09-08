module Spree
  module Payments
    module Subscribers
      # Recalculates an order's totals and payment state after a payment or
      # refund changed. Replaces the `after_save :update_order` callbacks that
      # used to live on `Spree::Payment` and `Spree::Refund`.
      class OrderRecalculation
        def call(event)
          order = Spree::Order.find_by(number: event.order_number)
          order.update! if order
        end
      end
    end
  end
end
