module Spree
  module Payments
    # Base class for the models owned by the Payments bounded context.
    #
    # When a payments database is configured (a `<env>_payments` entry in
    # database.yml, or the PAYMENTS_DATABASE_URL environment variable) the
    # context's tables live there and this class connects to it. Otherwise the
    # tables stay in the host application's database.
    class Record < Spree::Base
      self.abstract_class = true

      def self.database_config
        ENV['PAYMENTS_DATABASE_URL'].presence ||
          ActiveRecord::Base.configurations["#{Rails.env}_payments"]
      end

      def self.separate_database?
        database_config.present?
      end

      establish_connection(database_config) if separate_database?
    end
  end
end
