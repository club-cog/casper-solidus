module Spree
  module Payments
    # Outbox row for a payments domain event. Events are written in the same
    # transaction as the payment change and delivered to subscribers by
    # {Spree::Payments::Publisher}.
    class Event < Spree::Payments::Record
      self.table_name = 'spree_payment_events'

      serialize :payload, JSON

      validates :name, inclusion: { in: Spree::Payments::EVENTS }

      scope :unpublished, -> { where(published_at: nil).order(:id) }

      def order_number
        payload['order_number']
      end

      def published?
        published_at.present?
      end
    end
  end
end
