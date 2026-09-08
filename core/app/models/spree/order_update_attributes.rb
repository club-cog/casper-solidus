module Spree
  class OrderUpdateAttributes
    # @param order [Order] existing (persisted) order
    # @param attributes [Hash] attributes which are assigned to the new order.
    #   These attributes should already have been filtered.
    #   * :payments_attributes attributes
    def initialize(order, attributes, request_env: nil)
      @order = order
      @attributes = attributes.dup
      @payments_attributes = @attributes.delete(:payments_attributes) || []
      @request_env = request_env
    end

    # Assign the attributes to the order and save the order together with the
    # payments built from :payments_attributes.
    # @return true if saved, otherwise false and errors will be set on the order
    def apply
      assign_order_attributes
      payments = build_payments

      return false unless order.valid? & payments_valid?(payments)

      order.save!
      payments.each(&:save!)
      order.set_shipments_cost if order.shipments.any?
      true
    end

    private

    attr_reader :attributes, :payments_attributes, :order

    def assign_order_attributes
      order.assign_attributes attributes
    end

    def build_payments
      payments_attributes.map do |payment_attributes|
        PaymentCreate.new(order, payment_attributes, request_env: @request_env).build
      end
    end

    # Copies payment errors onto the order under "payments.<attribute>", the
    # key nested attributes used to produce.
    def payments_valid?(payments)
      payments.map do |payment|
        next true if payment.valid?

        payment.errors.each { |attribute, message| order.errors.add(:"payments.#{attribute}", message) }
        false
      end.all?
    end
  end
end
