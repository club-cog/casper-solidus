require 'net/http'
require 'json'

module Spree
  module Payments
    # Thin JSON-over-HTTP client for the Payments service.
    class Client
      class Error < StandardError; end

      def initialize(base_url = Spree::Config.payments_service_url)
        @base_uri = URI(base_url)
      end

      def get(path, params = {})
        uri = uri_for(path)
        uri.query = params.to_query if params.any?
        request(Net::HTTP::Get.new(uri))
      end

      def post(path, body = {})
        request(Net::HTTP::Post.new(uri_for(path)), body)
      end

      def patch(path, body = {})
        request(Net::HTTP::Patch.new(uri_for(path)), body)
      end

      def delete(path)
        request(Net::HTTP::Delete.new(uri_for(path)))
      end

      private

      def uri_for(path)
        URI.join(@base_uri, path)
      end

      def request(req, body = nil)
        req['Accept'] = 'application/json'
        if body
          req['Content-Type'] = 'application/json'
          req.body = body.to_json
        end

        response = Net::HTTP.start(@base_uri.host, @base_uri.port, use_ssl: @base_uri.scheme == 'https') do |http|
          http.request(req)
        end

        parsed = response.body.present? ? JSON.parse(response.body) : {}

        case response
        when Net::HTTPSuccess then parsed
        when Net::HTTPPaymentRequired then raise Spree::Core::GatewayError, parsed['error']
        else raise Error, "#{response.code} #{req.method} #{req.uri}: #{parsed['error']}"
        end
      end
    end
  end
end
