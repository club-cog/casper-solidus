module Spree
  module Admin
    class LogEntriesController < Spree::Admin::BaseController
      before_action :find_order_and_payment

      def index
        @log_entries = Spree::Payments.log_entries_for(@payment)
      end

      private

      def find_order_and_payment
        @order = Spree::Order.where(number: params[:order_id]).first!
        @payment = Spree::Payments.find_payment(@order, params[:payment_id])
      end
    end
  end
end
