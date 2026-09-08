# This class is responsible for building a default payment on an order, using a
# payment source that is already in the user's "wallet".
class Spree::Wallet::DefaultPaymentBuilder
  def initialize(order)
    @order = order
  end

  # Build a payment to be added to an order prior to moving into the "payment"
  # state.
  #
  # @return [Payment] the unsaved payment to be added, or nil if none.
  def build
    credit_card = order.user.try!(:default_credit_card)

    if credit_card.try!(:valid?) && Spree::Payments.credit_card_payments_count_for(order) == 0
      Spree::Payments.build_payment(order, payment_method_id: credit_card.payment_method_id, source: credit_card)
    end
  end

  private

  attr_reader :order
end
