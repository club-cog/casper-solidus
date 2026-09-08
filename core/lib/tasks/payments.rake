namespace :payments do
  namespace :db do
    desc "Runs the Payments service schema migrations (core/db/payments_migrate) against the payments database"
    task migrate: :environment do
      unless Spree::Payments::Record.separate_database?
        abort "No payments database configured (set PAYMENTS_DATABASE_URL or a #{Rails.env}_payments entry in database.yml)"
      end

      paths = [Spree::Core::Engine.root.join('db', 'payments_migrate').to_s]
      ActiveRecord::Base.establish_connection(Spree::Payments::Record.database_config)
      ActiveRecord::Migrator.migrate(paths)
    end
  end

  desc "Delivers payment domain events that are still waiting in the outbox"
  task deliver_events: :environment do
    Spree::Payments::Publisher.deliver_pending
  end
end
