module Spree
  module Payments
    # Service-backed implementation of the {Spree::Payments} facade, selected
    # by `Spree::Config.payments_service_enabled`.
    #
    # Commands are HTTP calls to the Payments service. Queries return
    # read-only `Spree::Payment` / `Spree::Refund` / log entry records built
    # from the service's JSON, so views and callers keep using the same
    # objects as with {ActiveRecordAdapter}.
    #
    # `build_payment` / `build_refund` still return unsaved local records: the
    # Payments models connect to the service's database (see {Record}), so the
    # few places constructing payments in-process keep working while they are
    # migrated to `create_payment!` / `create_refund!`.
    class RemoteAdapter
      def initialize(client = Spree::Payments::Client.new)
        @client = client
      end

      def process_order_payments!(order)
        process_with(order, 'process')
      end

      def authorize_order_payments!(order)
        process_with(order, 'authorize')
      end

      def capture_order_payments!(order)
        process_with(order, 'purchase')
      end

      def capture_order!(order, sorted_payment_method_classes)
        return if order.paid?

        @client.post(
          "#{order_path(order)}/capture",
          payment_method_classes: sorted_payment_method_classes.map(&:name),
          void_unused_payments: Spree::OrderCapturing.void_unused_payments
        )
      end

      def fire_payment_event!(payment, event, *args)
        response = @client.post("payments/#{payment.id}/events", event: event.to_s, args: args)
        payment.assign_attributes(response['payment']) if response['payment']
        response['success']
      end

      def cancel_completed_payments!(order)
        @client.post("#{order_path(order)}/cancel_completed")
      end

      def void_pending_store_credit_payments!(order)
        @client.post("#{order_path(order)}/void_pending_store_credit")
      end

      def invalidate_payments!(payments)
        payments.each { |payment| @client.post("payments/#{payment.id}/invalidate") }
      end

      def create_payment!(order, attributes)
        payment(@client.post(order_path(order), payment: serialize_attributes(attributes)))
      end

      def create_store_credit_payment!(order, store_credit, amount)
        payment(@client.post("#{order_path(order)}/store_credit", store_credit_id: store_credit.id, amount: amount.to_s))
      end

      def update_payment_amount!(payment, amount)
        response = @client.patch("payments/#{payment.id}", payment: { amount: amount.to_s })
        payment.assign_attributes(response)
      end

      def destroy_payments_for!(order)
        @client.delete(order_path(order))
      end

      def create_refund!(refund)
        response = @client.post(
          'refunds',
          refund: refund.attributes.slice('payment_id', 'amount', 'refund_reason_id', 'reimbursement_id')
        )
        refund.assign_attributes(response)
        refund
      end

      def build_payment(order, attributes = {})
        Spree::Payment.new(attributes.merge(order: order))
      end

      def build_refund(reimbursement, payment, amount)
        reimbursement.refunds.build(
          payment: payment,
          amount: amount,
          reason: Spree::RefundReason.return_processing_reason
        )
      end

      def payments_for(order, params = {})
        payments(@client.get(order_path(order), params))
      end

      def latest_payment_for(order)
        payments_for(order, order: 'created_at desc', limit: 1).first
      end

      def find_payment(order, id)
        payment(@client.get("#{order_path(order)}/#{id}"))
      end

      def unprocessed_payments_for(order)
        payments_for(order, state: 'checkout')
      end

      def valid_payments_for(order)
        payments_for(order, scope: 'valid')
      end

      def completed_payments_for(order)
        payments_for(order, state: 'completed')
      end

      def completed_store_credit_payments_for(order)
        payments_for(order, state: 'completed', source_type: Spree::StoreCredit.to_s)
      end

      def pending_payments_for(order)
        payments_for(order, state: 'pending')
      end

      def failed_payments_count_for(order)
        summary(order)['failed_count']
      end

      def risky_payments_count_for(order)
        summary(order)['risky_count']
      end

      def checkout_store_credit_payments_for(order)
        payments_for(order, state: 'checkout', source_type: Spree::StoreCredit.to_s)
      end

      def checkout_non_store_credit_payments_for(order)
        payments_for(order, state: 'checkout', scope: 'not_store_credits')
      end

      def checkout_payments_for_payment_method(payment)
        payments(@client.get("payments/#{payment.id}/superseded"))
      end

      def refunds_for(order)
        @client.get("#{order_path(order)}/refunds").map { |attrs| readonly(Spree::Refund, attrs) }
      end

      def log_entries_for(payment)
        @client.get("payments/#{payment.id}/log_entries").map { |attrs| readonly(Spree::Payments::LogEntry, attrs) }
      end

      def payment_total_for(order)
        decimal(summary(order)['payment_total'])
      end

      def refund_total_for(order)
        decimal(summary(order)['refund_total'])
      end

      def pending_authorized_total_for(order)
        decimal(summary(order)['pending_total'])
      end

      def valid_store_credit_total_for(order)
        decimal(summary(order)['valid_store_credit_total'])
      end

      def in_progress_total_for(order)
        decimal(summary(order)['in_progress_total'])
      end

      def credit_card_ids_for(order)
        summary(order)['credit_card_ids']
      end

      def valid_credit_card_ids_for(order)
        summary(order)['valid_credit_card_ids']
      end

      def source_ids_for_payment_method(order, payment_method_id)
        payments_for(order, payment_method_id: payment_method_id).map(&:source_id).uniq
      end

      def credit_card_payments_count_for(order)
        summary(order)['credit_card_count']
      end

      def any_payments_for?(order)
        summary(order)['count'] > 0
      end

      def any_valid_payments_for?(order)
        summary(order)['valid_count'] > 0
      end

      def any_offset_payments_for?(order)
        summary(order)['offset_count'] > 0
      end

      def any_non_reimbursement_refunds_for?(order)
        summary(order)['non_reimbursement_refund_count'] > 0
      end

      private

      def order_path(order)
        "orders/#{order.number}/payments"
      end

      # GET orders/:number/payments/summary returns the aggregates the order
      # side needs, in one round trip.
      def summary(order)
        @client.get("#{order_path(order)}/summary")
      end

      def process_with(order, action)
        return true if order.payment_total >= order.total

        @client.post("#{order_path(order)}/#{action}", total: order.total.to_s)
        true
      rescue Spree::Core::GatewayError => e
        order.errors.add(:base, e.message)
        !!Spree::Config[:allow_checkout_on_gateway_error]
      end

      def payments(list)
        list.map { |attrs| payment(attrs) }
      end

      def payment(attrs)
        readonly(Spree::Payment, attrs)
      end

      def readonly(klass, attrs)
        klass.instantiate(attrs.slice(*klass.column_names)).tap(&:readonly!)
      end

      def serialize_attributes(attributes)
        attributes.each_with_object({}) do |(key, value), hash|
          if value.is_a?(ActiveRecord::Base)
            hash["#{key}_type"] = value.class.name if key.to_s == 'source'
            hash["#{key}_id"] = value.id
          else
            hash[key.to_s] = value
          end
        end
      end

      def decimal(value)
        BigDecimal(value.to_s)
      end
    end
  end
end
