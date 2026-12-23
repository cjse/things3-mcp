# frozen_string_literal: true

require 'rack'
require 'json'

module Things3Mcp
  module Oauth
    module Helpers
      NO_STORE = { 'cache-control' => 'no-store', 'pragma' => 'no-cache' }.freeze
      PAGE_HEADERS = {
        'content-type' => 'text/html; charset=utf-8',
        'content-security-policy' => "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'",
        'x-frame-options' => 'DENY',
        'x-content-type-options' => 'nosniff',
        'referrer-policy' => 'no-referrer'
      }.merge(NO_STORE).freeze

      # Parameters like a[]=x arrive as arrays, and %ff as invalid text.
      def well_formed?(params)
        params.values.all? { |value| value.is_a?(String) && value.valid_encoding? }
      end

      def json(status, body, headers = {})
        [status, { 'content-type' => 'application/json' }.merge(NO_STORE).merge(headers), [JSON.generate(body)]]
      end

      def oauth_error(status, error, description = nil)
        body = { error: error }
        body[:error_description] = description if description
        json(status, body)
      end

      def html(status, body, headers = {})
        [status, PAGE_HEADERS.merge(headers), [body]]
      end

      def self.base64url(bytes)
        [bytes].pack('m0').tr('+/', '-_').delete('=')
      end

      def h(text)
        Rack::Utils.escape_html(text.to_s)
      end
    end
  end
end
