module Spree
  # Facade for the Payments bounded context.
  #
  # Code outside of the context (orders, reimbursements, controllers,
  # gateways) goes through this module instead of touching `Spree::Payment`,
  # `Spree::Refund` or the `Spree::Order#payments` association.
  #
  # Two adapters implement the operations below:
  #
  # * {Spree::Payments::ActiveRecordAdapter} runs the context in-process
  #   against ActiveRecord.
  # * {Spree::Payments::RemoteAdapter} calls the extracted payments service.
  #
  # The `payments_service_enabled` preference picks the adapter, so the remote
  # implementation can be rolled out and rolled back without touching callers.
  #
  # The context publishes domain events (see {Spree::Payments::Publisher});
  # the order side reacts to them through the subscribers registered in
  # {Spree::Payments.subscribe} instead of being called back from the models.
  module Payments
    COMMANDS = [
      :process_order_payments!,
      :authorize_order_payments!,
      :capture_order_payments!,
      :capture_order!,
      :fire_payment_event!,
      :cancel_completed_payments!,
      :void_pending_store_credit_payments!,
      :invalidate_payments!,
      :create_payment!,
      :create_store_credit_payment!,
      :update_payment_amount!,
      :destroy_payments_for!,
      :create_refund!
    ].freeze

    QUERIES = [
      :build_payment,
      :build_refund,
      :payments_for,
      :latest_payment_for,
      :find_payment,
      :unprocessed_payments_for,
      :valid_payments_for,
      :completed_payments_for,
      :completed_store_credit_payments_for,
      :pending_payments_for,
      :failed_payments_count_for,
      :risky_payments_count_for,
      :checkout_store_credit_payments_for,
      :checkout_non_store_credit_payments_for,
      :checkout_payments_for_payment_method,
      :refunds_for,
      :log_entries_for,
      :payment_total_for,
      :refund_total_for,
      :pending_authorized_total_for,
      :valid_store_credit_total_for,
      :in_progress_total_for,
      :credit_card_ids_for,
      :valid_credit_card_ids_for,
      :source_ids_for_payment_method,
      :credit_card_payments_count_for,
      :any_payments_for?,
      :any_valid_payments_for?,
      :any_offset_payments_for?,
      :any_non_reimbursement_refunds_for?
    ].freeze

    OPERATIONS = (COMMANDS + QUERIES).freeze

    # Names of the domain events published by the context.
    EVENTS = %w(
      payment.created
      payment.updated
      payment.processing
      payment.failed
      payment.pending
      payment.completed
      payment.void
      payment.invalid
      refund.created
    ).freeze

    class << self
      delegate(*OPERATIONS, to: :adapter)

      # @return [Object] the adapter payment operations are routed to.
      def adapter
        return remote_adapter if Spree::Config.payments_service_enabled
        active_record_adapter
      end

      def active_record_adapter
        @active_record_adapter ||= Spree::Payments::ActiveRecordAdapter.new
      end

      def remote_adapter
        @remote_adapter ||= Spree::Payments::RemoteAdapter.new
      end

      # Drops the memoized adapters. Used by tests and after changing the
      # payments service preferences at runtime.
      def reset_adapters!
        @active_record_adapter = nil
        @remote_adapter = nil
      end

      # Registers a subscriber for one or more payments domain events.
      #
      # @param event_names [Array<String>] e.g. "payment.completed"
      # @param subscriber [#call] called with a {Spree::Payments::Event}
      def subscribe(*event_names, subscriber)
        event_names.flatten.each { |name| subscriptions[name.to_s] << subscriber }
      end

      def subscribers_for(event_name)
        subscriptions[event_name.to_s]
      end

      def subscriptions
        @subscriptions ||= Hash.new { |hash, key| hash[key] = [] }
      end

      def reset_subscriptions!
        @subscriptions = nil
      end
    end
  end
end
