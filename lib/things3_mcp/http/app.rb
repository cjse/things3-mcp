# frozen_string_literal: true

require 'rack'
require_relative 'config'
require_relative 'token_auth'
require_relative 'mcp_endpoint'
require_relative '../oauth/store'
require_relative '../oauth/request_guard'
require_relative '../oauth/metadata'
require_relative '../oauth/register'
require_relative '../oauth/authorize'
require_relative '../oauth/token'

module Things3Mcp
  module Http
    # Builds the Rack application: OAuth endpoints plus the guarded MCP transport.
    module App
      module_function

      def build(config: Config.from_env, store: nil, native: NativeServer.new)
        store ||= Oauth::Store.new(File.join(config.data_dir, 'oauth.json'), password: config.login_password)
        mcp = McpEndpoint.new(native, allowed_hosts: [config.host], read_only: config.read_only)

        Rack::Builder.new do
          map('/.well-known') { run Oauth::Metadata.new(config) }
          { '/register' => Oauth::Register.new(store), '/authorize' => Oauth::Authorize.new(store, config),
            '/token' => Oauth::Token.new(store) }.each do |path, endpoint|
            map(path) do
              use Oauth::RequestGuard
              run endpoint
            end
          end
          map('/mcp') do
            use TokenAuth, config: config, store: store
            run mcp
          end
          map('/') do
            run lambda { |env|
              next [404, { 'content-type' => 'text/plain' }, ["Not found\n"]] unless ['', '/'].include?(env['PATH_INFO'])

              [200, { 'content-type' => 'text/plain' }, ["things3-mcp. MCP endpoint: #{config.mcp_url}\n"]]
            }
          end
        end.to_app
      end
    end
  end
end
