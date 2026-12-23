# frozen_string_literal: true

require 'mcp'
require 'timeout'

module Things3Mcp
  # Things' own MCP server. Every request gets a child process of its own.
  # Starting one takes about 40 ms, and there is no shared process to lock,
  # restart after a crash, or replace after a Things update.
  class NativeServer
    COMMAND = ['/Applications/Things3.app/Contents/MacOS/thingscli', 'mcp'].freeze
    TIMEOUT = 30

    # Raised before a call is sent, so nothing in Things has changed.
    class Unavailable < StandardError; end

    # Raised once a call may have been sent, so its changes may already be applied.
    class NoAnswer < StandardError; end

    Description = Data.define(:instructions, :tools)

    def initialize(command: COMMAND, timeout: TIMEOUT)
      @executable, *@args = command
      @timeout = timeout
    end

    # Changes when a Things update replaces the executable.
    def version
      stat = File.stat(@executable)
      [stat.mtime, stat.ino]
    rescue SystemCallError
      raise Unavailable, "#{@executable} is missing, Things 3.26 or later is needed"
    end

    def describe
      session { |client| Description.new(instructions: client.instructions, tools: client.tools) }
    rescue NoAnswer, MCP::Client::ServerError => e
      raise Unavailable, e.message
    end

    # Returns the `result` of the tools/call response as Things sent it. Raises
    # MCP::Client::ServerError when Things answers with a JSON-RPC error.
    def call_tool(name, arguments)
      session { |client| client.call_tool(name: name, arguments: arguments).fetch('result') }
    end

    private

    # The time limit covers the handshake and the call together. The client's own
    # read timeout starts again with every line, and does not stop a partial one.
    def session
      transport = MCP::Client::Stdio.new(command: @executable, args: @args)
      client = MCP::Client.new(transport: transport)
      connected = false
      Timeout.timeout(@timeout, nil, "timed out after #{@timeout} seconds") do
        client.connect(client_info: { name: 'things3-mcp', version: VERSION }, mode: :legacy)
        connected = true
        yield client
      end
    rescue MCP::Client::ServerError
      raise
    rescue StandardError => e
      raise connected ? NoAnswer : Unavailable, e.message
    ensure
      transport.close
    end
  end
end
