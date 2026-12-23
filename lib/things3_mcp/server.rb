# frozen_string_literal: true

require 'mcp'

module Things3Mcp
  # Builds the MCP server that clients talk to. It lists the exposed native
  # tools and passes their calls to Things.
  module Server
    # Left out: tools for windows, selection, and screenshots, which only help
    # someone at the Mac, and tools for settings and app status.
    EXPOSED_TOOLS = %w[
      FindItems GetListContents CreateOrUpdateItems ReorderItems DuplicateItems
      CreateNextCopiesOfRepeatingItems DeleteItems
    ].freeze

    ANNOTATIONS = {
      'title' => :title,
      'readOnlyHint' => :read_only_hint,
      'destructiveHint' => :destructive_hint,
      'idempotentHint' => :idempotent_hint,
      'openWorldHint' => :open_world_hint
    }.freeze

    module_function

    def build(native, read_only: false)
      description = native.describe
      exposed = description.tools.select { |tool| EXPOSED_TOOLS.include?(tool.name) }
      exposed.select! { |tool| tool.annotations.to_h['readOnlyHint'] == true } if read_only

      MCP::Server.new(
        name: 'things3-mcp',
        title: 'Things 3',
        version: VERSION,
        instructions: description.instructions,
        tools: exposed.map { |tool| proxy_tool(tool, native) },
        configuration: MCP::Configuration.new(
          exception_reporter: ->(exception, _context) { report(exception) },
          # Things validates arguments itself, with errors written for the model.
          validate_tool_call_arguments: false
        )
      )
    end

    def proxy_tool(tool, native)
      MCP::Tool.define(
        name: tool.name,
        title: tool.title,
        description: tool.description,
        input_schema: tool.input_schema,
        output_schema: tool.output_schema,
        annotations: tool.annotations.to_h.slice(*ANNOTATIONS.keys).transform_keys(ANNOTATIONS)
      ) do |server_context:, **arguments|
        Server.call(native, tool.name, arguments)
      end
    end

    def call(native, name, arguments)
      result = native.call_tool(name, arguments)
      structured = result.key?('structuredContent') ? { structured_content: result['structuredContent'] } : {}
      MCP::Tool::Response.new(result['content'], error: result['isError'], meta: result['_meta'], **structured)
    rescue NativeServer::Unavailable => e
      failure(name, "Could not reach Things: #{e.message}. Nothing was changed.")
    rescue NativeServer::NoAnswer => e
      failure(name, "No answer from Things: #{e.message}. If this call makes changes, they may already be " \
                    'applied. Check before you try again.')
    rescue MCP::Client::ServerError => e
      failure(name, e.message, log: "JSON-RPC error #{e.code}")
    end

    def failure(name, message, log: message)
      $stderr.puts "[things3-mcp] #{name}: #{log}"
      MCP::Tool::Response.new([{ type: 'text', text: message }], error: true)
    end

    # The context that the gem reports holds the whole request, so to-do titles
    # and notes. Keep it out of the log.
    def report(exception)
      $stderr.puts "[things3-mcp] #{exception.class}: #{exception.message}"
      $stderr.puts exception.backtrace.first(5).join("\n") if exception.backtrace
    end
  end
end
