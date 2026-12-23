# frozen_string_literal: true

require 'json'
require 'mcp'

module Things3Mcp
  module Http
    # Serves MCP over Streamable HTTP. Reads the tool list from Things on the
    # first request, and again after a Things update.
    class McpEndpoint
      def initialize(native, allowed_hosts:, read_only: false)
        @native = native
        @read_only = read_only
        @allowed_hosts = allowed_hosts
        @lock = Mutex.new
      end

      def call(env)
        transport.call(env)
      rescue NativeServer::Unavailable => e
        $stderr.puts "[things3-mcp] #{e.message}"
        unavailable(e.message)
      end

      private

      def transport
        @lock.synchronize do
          version = @native.version
          @transport = build_transport unless version == @version
          @version = version
          @transport
        end
      end

      def build_transport
        MCP::Server::Transports::StreamableHTTPTransport.new(
          Server.build(@native, read_only: @read_only),
          stateless: true,
          allowed_hosts: @allowed_hosts
        )
      end

      def unavailable(message)
        [
          503,
          { 'content-type' => 'application/json' },
          [JSON.generate({ jsonrpc: '2.0', error: { code: -32_000, message: "Could not reach Things: #{message}" }, id: nil })]
        ]
      end
    end
  end
end
