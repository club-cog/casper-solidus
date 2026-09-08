module Spree
  module Payments
    # In-process implementation of the {Spree::Payments} facade. It is the only
    # place outside of the context's own models allowed to query
    # `Spree::Payment` / `Spree::Refund`.
    #
    # Payments reference their order by number (see
    # {Spree::Payment#order_number}), so every query here is keyed on
    # `order.number` rather than on a foreign key.
    class ActiveRecordAdapter
      def process_order_payments!(order)
        process_with(order, :process!)
      end

      def authorize_order_payments!(order)
        process_with(order, :authorize!)
      end

      def capture_order_payments!(order)
        process_with(order, :purchase!)
      end

      # Captures an order's authorized payments, honouring the payment method
      # priority configured on {Spree::OrderCapturing}.
      def capture_order!(order, sorted_payment_method_classes)
        return if order.paid?

        Spree::OrderMutex.with_lock!(order) do
          uncaptured_amount = order.display_total.cents

          sorted_pending_payments(order, sorted_payment_method_classes).each do |payment|
            amount = [uncaptured_amount, payment.money.cents].min

            if amount > 0
              payment.capture!(amount)
              uncaptured_amount -= amount
            elsif Spree::OrderCapturing.void_unused_payments
              payment.void_transaction!
            end
          end
        end
      end

      # Runs one of the payment source actions (authorize, capture, purchase,
      # void_transaction, credit, failure, ...) on a payment.
      def fire_payment_event!(payment, event, *args)
        payment.public_send("#{event}!", *args)
      end

      def cancel_completed_payments!(order)
        completed_payments_for(order).each(&:cancel!)
      end

      def void_pending_store_credit_payments!(order)
        payments_for(order).store_credits.pending.each(&:void_transaction!)
      end

      def invalidate_payments!(payments)
        payments.each(&:invalidate!)
      end

      def create_payment!(order, attributes)
        build_payment(order, attributes).tap(&:save!)
      end

      def create_store_credit_payment!(order, store_credit, amount)
        create_payment!(
          order,
          source: store_credit,
          payment_method: Spree::PaymentMethod::StoreCredit.first,
          amount: amount,
          state: 'checkout',
          response_code: store_credit.generate_authorization_code
        )
      end

      def update_payment_amount!(payment, amount)
        payment.update_attributes!(amount: amount)
      end

      def destroy_payments_for!(order)
        payments_for(order).destroy_all
      end

      # Persists a refund and sends it to the gateway; a gateway error rolls
      # the refund back.
      def create_refund!(refund)
        Spree::Refund.transaction do
          refund.save!
          refund.perform!
        end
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

      def payments_for(order)
        Spree::Payment.for_order(order)
      end

      def latest_payment_for(order)
        payments_for(order).reorder(created_at: :desc).first
      end

      def find_payment(order, id)
        payments_for(order).find(id)
      end

      def unprocessed_payments_for(order)
        payments_for(order).select(&:checkout?)
      end

      def valid_payments_for(order)
        payments_for(order).valid
      end

      def completed_payments_for(order)
        payments_for(order).completed
      end

      def completed_store_credit_payments_for(order)
        completed_payments_for(order).store_credits
      end

      def pending_payments_for(order)
        payments_for(order).pending
      end

      def failed_payments_count_for(order)
        payments_for(order).failed.count
      end

      def risky_payments_count_for(order)
        payments_for(order).risky.count
      end

      def checkout_store_credit_payments_for(order)
        payments_for(order).store_credits.checkout
      end

      def checkout_non_store_credit_payments_for(order)
        payments_for(order).checkout.not_store_credits
      end

      # Checkout payments on the same order sharing a payment method, used to
      # invalidate payments superseded by a newly created one.
      def checkout_payments_for_payment_method(payment)
        Spree::Payment.where(order_number: payment.order_number).checkout.where(
          payment_method_id: payment.payment_method_id
        ).where.not(id: payment.id)
      end

      def refunds_for(order)
        Spree::Refund.where(payment_id: payments_for(order).select(:id)).includes(:reason)
      end

      def log_entries_for(payment)
        payment.log_entries
      end

      def payment_total_for(order)
        completed_payments_for(order).includes(:refunds).map { |payment|
          payment.amount - payment.refunds.sum(:amount)
        }.sum
      end

      def refund_total_for(order)
        refunds_for(order).sum(:amount)
      end

      def pending_authorized_total_for(order)
        pending_payments_for(order).sum(:amount)
      end

      def valid_store_credit_total_for(order)
        payments_for(order).store_credits.valid.sum(:amount)
      end

      # Total of the payments which are on their way to being captured.
      def in_progress_total_for(order)
        payments_for(order).where(state: %w(checkout pending)).sum(:amount)
      end

      def credit_card_ids_for(order)
        payments_for(order).from_credit_card.pluck(:source_id).uniq
      end

      def valid_credit_card_ids_for(order)
        payments_for(order).from_credit_card.valid.pluck(:source_id).uniq
      end

      def source_ids_for_payment_method(order, payment_method_id)
        payments_for(order).where(payment_method_id: payment_method_id).pluck(:source_id).uniq
      end

      def credit_card_payments_count_for(order)
        payments_for(order).from_credit_card.count
      end

      def any_payments_for?(order)
        payments_for(order).exists?
      end

      def any_valid_payments_for?(order)
        valid_payments_for(order).exists?
      end

      def any_offset_payments_for?(order)
        payments_for(order).offset_payment.exists?
      end

      def any_non_reimbursement_refunds_for?(order)
        refunds_for(order).non_reimbursement.exists?
      end

      private

      def sorted_pending_payments(order, sorted_payment_method_classes)
        pending_payments_for(order).sort_by do |payment|
          [sorted_payment_method_classes.index(payment.payment_method.class), payment.id]
        end
      end

      # Processes the order's pending payments and returns whether checkout may
      # continue. Gateway errors are converted according to the
      # `allow_checkout_on_gateway_error` preference.
      def process_with(order, method)
        return true if order.payment_total >= order.total

        unprocessed_payments_for(order).each do |payment|
          break if payment_total_for(order) >= order.total

          payment.public_send(method)
        end
        true
      rescue Spree::Core::GatewayError => e
        order.errors.add(:base, e.message)
        !!Spree::Config[:allow_checkout_on_gateway_error]
      end
    end
  end
end
