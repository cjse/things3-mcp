# frozen_string_literal: true

require 'mcp'

module Things3Mcp
  # Things' own MCP server. Every request gets a child process of its own.
  # Starting one takes about 40 ms, and there is no shared process to lock,
  # restart after a crash, or replace after a Things update.
  class NativeServer
    COMMAND = ['/Applications/Things3.app/Contents/MacOS/thingscli', 'mcp'].freeze
    TIMEOUT = 30

    # Raised before a call is sent, so nothing in Things has changed.
    class Unavailable < StandardError; end

    # Raised after a call is sent, so its changes may already be applied.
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
    rescue NoAnswer => e
      raise Unavailable, e.message
    end

    # Returns the `result` of the tools/call response as Things sent it.
    def call_tool(name, arguments)
      session { |client| client.call_tool(name: name, arguments: arguments) }.fetch('result')
    end

    private

    def session
      transport = MCP::Client::Stdio.new(command: @executable, args: @args, read_timeout: @timeout)
      client = MCP::Client.new(transport: transport)
      connect(client)
      yield client
    rescue MCP::Client::RequestHandlerError => e
      raise NoAnswer, e.message
    ensure
      transport.close
    end

    def connect(client)
      client.connect(client_info: { name: 'things3-mcp', version: VERSION })
    rescue MCP::Client::RequestHandlerError => e
      raise Unavailable, e.message
    end
  end
end
