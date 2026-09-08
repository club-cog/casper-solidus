module Spree
  module Admin
    class RefundsController < ResourceController
      belongs_to 'spree/payment'
      before_action :load_order

      helper_method :refund_reasons

      rescue_from Spree::Core::GatewayError, with: :spree_core_gateway_error

      # Refunds are persisted and sent to the gateway by the Payments facade
      # rather than by model callbacks on save.
      def create
        @object.attributes = permitted_resource_params
        if @object.valid?
          Spree::Payments.create_refund!(@object)
          flash[:success] = flash_message_for(@object, :successfully_created)
          redirect_to location_after_save
        else
          flash.now[:error] = @object.errors.full_messages.join(", ")
          render :new
        end
      end

      private

      def location_after_save
        admin_order_payments_path(@payment.order)
      end

      def load_order
        # the spree/admin/shared/order_tabs partial expects the @order instance variable to be set
        @order = @payment.order if @payment
      end

      def refund_reasons
        @refund_reasons ||= RefundReason.active.all
      end

      def build_resource
        super.tap do |refund|
          refund.amount = refund.payment.credit_allowed
        end
      end

      def spree_core_gateway_error(error)
        flash[:error] = error.message
        render :new
      end
    end
  end
end
