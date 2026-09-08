module Spree
  class Order < Spree::Base
    # Order-side entry points into the Payments context. They exist because
    # the checkout state machine calls them on the order; the work itself
    # happens behind the {Spree::Payments} facade.
    module Payments
      # Processes any pending payments. Returns a boolean used by the checkout
      # state machine to determine success or failure of the order's
      # 'complete' event.
      def process_payments!
        refreshing_payment_total { ::Spree::Payments.process_order_payments!(self) }
      end

      def authorize_payments!
        refreshing_payment_total { ::Spree::Payments.authorize_order_payments!(self) }
      end

      def capture_payments!
        refreshing_payment_total { ::Spree::Payments.capture_order_payments!(self) }
      end

      def unprocessed_payments
        ::Spree::Payments.unprocessed_payments_for(self)
      end

      private

      # Payment events update the order asynchronously from this instance's
      # point of view, so pull the fresh total before the state machine reads it.
      def refreshing_payment_total
        yield
      ensure
        updater.update_payment_total
      end
    end
  end
end
