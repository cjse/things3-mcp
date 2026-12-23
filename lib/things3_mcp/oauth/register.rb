# frozen_string_literal: true

require_relative 'helpers'

module Things3Mcp
  module Oauth
    # RFC 7591 dynamic client registration, restricted to Claude's redirect URIs.
    class Register
      include Helpers

      # Anthropic announced claude.com as a possible future host for the callback.
      ALLOWED_REDIRECTS = [
        %r{\Ahttps://claude\.(ai|com)/api/mcp/auth_callback\z},
        %r{\Ahttp://localhost(:\d{1,5})?/callback\z},
        %r{\Ahttp://127\.0\.0\.1(:\d{1,5})?/callback\z}
      ].freeze
      MAX_REDIRECTS = 5
      MAX_NAME_LENGTH = 100

      def self.allowed_redirect?(uri)
        ALLOWED_REDIRECTS.any? { |pattern| uri.to_s.match?(pattern) }
      end

      def initialize(store)
        @store = store
      end

      def call(env)
        request = Rack::Request.new(env)
        return [405, { 'allow' => 'POST' }, []] unless request.post?

        body = JSON.parse(request.body.read)
        return oauth_error(400, 'invalid_client_metadata', 'Body must be a JSON object') unless body.is_a?(Hash)

        uris = Array(body['redirect_uris']).select { |u| self.class.allowed_redirect?(u) }.first(MAX_REDIRECTS)
        return oauth_error(400, 'invalid_redirect_uri', 'Only Claude redirect URIs are accepted') if uris.empty?

        name = body['client_name']&.to_s&.scrub&.slice(0, MAX_NAME_LENGTH)
        id = @store.register_client(redirect_uris: uris, client_name: name)
        json(201, {
          client_id: id,
          client_name: name,
          redirect_uris: uris,
          token_endpoint_auth_method: 'none',
          grant_types: %w[authorization_code refresh_token],
          response_types: ['code']
        }.compact)
      rescue JSON::ParserError
        oauth_error(400, 'invalid_client_metadata', 'Body must be JSON')
      end
    end
  end
end
