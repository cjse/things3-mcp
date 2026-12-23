# frozen_string_literal: true

require 'rack'
require_relative 'helpers'

module Things3Mcp
  module Oauth
    # Answers oversized and malformed requests to the OAuth endpoints, which
    # anyone can reach.
    class RequestGuard
      include Helpers

      MAX_BODY_BYTES = 16 * 1024

      def initialize(app)
        @app = app
      end

      def call(env)
        return oauth_error(413, 'invalid_request', 'Body is too large') if env['CONTENT_LENGTH'].to_i > MAX_BODY_BYTES

        @app.call(env)
      rescue Rack::BadRequest
        oauth_error(400, 'invalid_request', 'Malformed parameters')
      end
    end
  end
end
