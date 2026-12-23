# frozen_string_literal: true

require 'spec_helper'
require 'rack/test'
require 'tmpdir'
require 'things3_mcp/http/mcp_endpoint'

RSpec.describe Things3Mcp::Http::McpEndpoint do
  include Rack::Test::Methods

  let(:tmpdir) { Dir.mktmpdir }
  let(:things) { FakeThings.new(tmpdir) }
  let(:timeout) { 10 }
  let(:app) { described_class.new(things.native(timeout: timeout), allowed_hosts: ['mac.example.ts.net']) }

  after { FileUtils.rm_rf(tmpdir) }

  def rpc(method, params = {})
    header 'Host', 'mac.example.ts.net'
    post '/', JSON.generate(jsonrpc: '2.0', id: 1, method: method, params: params),
         'CONTENT_TYPE' => 'application/json', 'HTTP_ACCEPT' => 'application/json, text/event-stream'
    JSON.parse(last_response.body)
  end

  def call_tool(name, arguments = {})
    rpc('tools/call', { name: name, arguments: arguments })
  end

  def listed_tools
    rpc('tools/list').dig('result', 'tools').to_h { |tool| [tool['name'], tool] }
  end

  it 'passes on the instructions from Things' do
    result = rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'spec', version: '1' } })
    expect(result.dig('result', 'instructions')).to eq('Instructions from Things')
  end

  it 'lists the exposed tools with their schemas and hints, and hides the others' do
    expect(listed_tools.keys).to contain_exactly('FindItems', 'DeleteItems')
    expect(listed_tools['FindItems']).to include('description' => 'Finds items.')
    expect(listed_tools['FindItems']['inputSchema']).to include('properties' => { 'title' => { 'type' => 'string' } })
    expect(listed_tools['DeleteItems']['annotations']).to include('destructiveHint' => true, 'readOnlyHint' => false)
  end

  it 'passes arguments and results through unchanged' do
    arguments = { 'creation-date' => { 'from' => '2026-01-01' }, 'items' => [{ 'add-tags' => ['å'] }] }
    result = call_tool('FindItems', arguments)['result']
    expect(result).to include('structuredContent' => { 'echo' => arguments }, 'isError' => false)
    expect(result['content']).to eq([{ 'type' => 'text', 'text' => 'found' }])
  end

  it 'does not send a call to a hidden tool' do
    expect(call_tool('SetSettings')['error']['message']).to be_a(String)
    expect(things.calls).to be_empty
  end

  it 'passes on errors from Things' do
    result = call_tool('FindItems', { title: 'reject' })['result']
    expect(result).to include('isError' => true)
    expect(result.dig('content', 0, 'text')).to eq('Invalid arguments: from Things')
  end

  it 'answers concurrent calls with their own results' do
    server = Things3Mcp::Server.build(things.native)
    echoes = Array.new(4) do |n|
      Thread.new do
        request = { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'FindItems', arguments: { n: n } } }
        JSON.parse(server.handle_json(JSON.generate(request))).dig('result', 'structuredContent', 'echo', 'n')
      end
    end
    expect(echoes.map(&:value)).to eq([0, 1, 2, 3])
  end

  describe 'when Things fails' do
    before { allow($stderr).to receive(:puts) }

    it 'warns that a change may be applied after a crash, does not retry, and serves the next call' do
      result = call_tool('FindItems', { title: 'crash' })['result']
      expect(result).to include('isError' => true)
      expect(result.dig('content', 0, 'text')).to include('may already be applied')
      expect(things.calls.size).to eq(1)

      expect(call_tool('FindItems')['result']).to include('isError' => false)
    end

    context 'with a short timeout' do
      let(:timeout) { 1 }

      it 'stops waiting for a call that hangs' do
        expect(call_tool('FindItems', { title: 'hang' }).dig('result', 'content', 0, 'text')).to include('Timed out')
        expect(things.calls.size).to eq(1)
      end
    end

    it 'answers 503 while Things is missing and recovers when it is back' do
      things.uninstall
      expect(rpc('tools/list')['error']['message']).to include('Things 3.26 or later')
      expect(last_response.status).to eq(503)

      things.install
      expect(listed_tools).to include('FindItems')
    end
  end

  it 'reads the tools again after a Things update' do
    expect(listed_tools['FindItems']['description']).to eq('Finds items.')
    things.update { |source| source.sub('Finds items.', 'Finds more items.') }
    expect(listed_tools['FindItems']['description']).to eq('Finds more items.')
  end
end
