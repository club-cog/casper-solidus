module Spree
  module Payments
    module Subscribers
      # Records an "eligible" event on the store credit a new payment was
      # created from. Store credit is external to the payments context, so it
      # is updated from the `payment.created` event rather than from a
      # callback on `Spree::Payment`.
      class StoreCreditEligibility
        def call(event)
          store_credit_id = event.payload['store_credit_id']
          return if store_credit_id.nil?

          Spree::StoreCredit.find(store_credit_id).update_attributes!(
            action: Spree::StoreCredit::ELIGIBLE_ACTION,
            action_amount: event.payload['amount'],
            action_authorization_code: event.payload['response_code']
          )
        end
      end
    end
  end
end
