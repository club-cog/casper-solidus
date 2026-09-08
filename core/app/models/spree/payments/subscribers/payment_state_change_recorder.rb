module Spree
  module Payments
    module Subscribers
      # Writes a {Spree::Payments::StateChange} row for every payment state
      # transition event.
      class PaymentStateChangeRecorder
        def call(event)
          Spree::Payments::StateChange.create!(
            stateful_type: 'Spree::Payment',
            stateful_id: event.payload['payment_id'],
            previous_state: event.payload['previous_state'],
            next_state: event.payload['next_state'],
            name: 'payment'
          )
        end
      end
    end
  end
end
