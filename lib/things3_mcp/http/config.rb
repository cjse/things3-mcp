# frozen_string_literal: true

require 'uri'

module Things3Mcp
  module Http
    # Settings for the HTTP server, read from the environment.
    class Config
      LOOPBACK_HOSTS = %w[localhost 127.0.0.1 [::1]].freeze
      MIN_SECRET_LENGTH = 16

      attr_reader :public_url, :login_password, :auth_token, :data_dir, :read_only

      def self.from_env(env = ENV)
        new(
          public_url: env.fetch('MCP_PUBLIC_URL', "http://127.0.0.1:#{env.fetch('PORT', '9292')}"),
          login_password: env['MCP_LOGIN_PASSWORD'],
          auth_token: env['MCP_AUTH_TOKEN'],
          data_dir: env.fetch('MCP_DATA_DIR', File.expand_path('../../../data', __dir__)),
          read_only: env['MCP_READ_ONLY']
        )
      end

      def initialize(public_url:, login_password:, auth_token: nil, data_dir:, read_only: nil)
        @public_url = public_url.to_s.sub(%r{/+\z}, '')
        @login_password = blank?(login_password) ? nil : login_password
        @auth_token = blank?(auth_token) ? nil : auth_token
        @data_dir = data_dir
        @read_only = parse_read_only(read_only)
        check_public_url
        raise ArgumentError, 'MCP_LOGIN_PASSWORD is required' if @login_password.nil?

        check_secret('MCP_LOGIN_PASSWORD', @login_password)
        check_secret('MCP_AUTH_TOKEN', @auth_token) if @auth_token
      end

      def host
        URI(public_url).host
      end

      def mcp_url = "#{public_url}/mcp"
      def resource_metadata_url = "#{public_url}/.well-known/oauth-protected-resource"

      private

      def check_public_url
        raise ArgumentError, 'MCP_PUBLIC_URL is not a valid URL' if blank?(host)
        return if public_url.start_with?('https://')
        return if public_url.start_with?('http://') && LOOPBACK_HOSTS.include?(host)

        raise ArgumentError, 'MCP_PUBLIC_URL must start with https://. Plain http only works for localhost.'
      rescue URI::InvalidURIError
        raise ArgumentError, 'MCP_PUBLIC_URL is not a valid URL'
      end

      # A typo must not leave the write tools on.
      def parse_read_only(value)
        case value.to_s.strip.downcase
        when 'true' then true
        when '', 'false' then false
        else raise ArgumentError, 'MCP_READ_ONLY must be true or false'
        end
      end

      def check_secret(name, value)
        return if value.length >= MIN_SECRET_LENGTH

        raise ArgumentError, "#{name} must have at least #{MIN_SECRET_LENGTH} characters. Generate one with: openssl rand -base64 32"
      end

      def blank?(value)
        value.nil? || value.to_s.strip.empty?
      end
    end
  end
end
