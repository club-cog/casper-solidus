module Spree
  module Payments
    # Outbox publisher. `publish` writes the event in the same transaction as
    # the payment change, then tries to deliver it to the subscribers
    # registered on {Spree::Payments}. A subscriber failure never rolls back
    # the payment: the event stays unpublished and is redelivered by
    # {.deliver_pending} (`rake payments:deliver_events`).
    class Publisher
      def self.publish(name, payload)
        event = Spree::Payments::Event.create!(name: name, payload: payload)
        deliver(event)
        event
      end

      def self.deliver_pending
        Spree::Payments::Event.unpublished.find_each { |event| deliver(event) }
      end

      def self.deliver(event)
        Spree::Payments.subscribers_for(event.name).each { |subscriber| subscriber.call(event) }
        event.update_columns(published_at: Time.current)
      rescue StandardError => e
        Rails.logger.error("[Spree::Payments] #{event.name} ##{event.id} not delivered: #{e.class}: #{e.message}")
      end
    end
  end
end
