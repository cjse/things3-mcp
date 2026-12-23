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
  let(:read_only) { false }
  let(:app) do
    described_class.new(things.native(timeout: timeout), allowed_hosts: ['mac.example.ts.net'], read_only: read_only)
  end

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

  context 'when read-only' do
    let(:read_only) { true }

    it 'lists only the tools that Things marks as read-only, and does not send calls to the others' do
      expect(listed_tools.keys).to eq(['FindItems'])
      expect(call_tool('DeleteItems')['error']['message']).to be_a(String)
      expect(things.calls).to be_empty
      expect(call_tool('FindItems')['result']).to include('isError' => false)
    end
  end

  it 'passes on errors from Things' do
    result = call_tool('FindItems', { title: 'reject' })['result']
    expect(result).to include('isError' => true)
    expect(result.dig('content', 0, 'text')).to eq('Invalid arguments: from Things')
  end

  it 'answers concurrent calls with their own results' do
    endpoint = app
    echoes = Array.new(4) do |n|
      Thread.new do
        body = JSON.generate(jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'FindItems', arguments: { n: n } })
        response = Rack::MockRequest.new(endpoint).post(
          '/', 'HTTP_HOST' => 'mac.example.ts.net', 'CONTENT_TYPE' => 'application/json',
               'HTTP_ACCEPT' => 'application/json, text/event-stream', input: body
        )
        JSON.parse(response.body).dig('result', 'structuredContent', 'echo', 'n')
      end
    end
    expect(echoes.map(&:value)).to eq([0, 1, 2, 3])
  end

  describe 'when Things fails' do
    let(:log) { StringIO.new }

    around do |example|
      original = $stderr
      $stderr = log
      example.run
    ensure
      $stderr = original
    end

    def error_text(result)
      expect(result).to include('isError' => true)
      result.dig('content', 0, 'text')
    end

    it 'warns that a change may be applied after a crash, does not retry, and serves the next call' do
      expect(error_text(call_tool('FindItems', { title: 'crash' })['result'])).to include('may already be applied')
      expect(things.calls.size).to eq(1)

      expect(call_tool('FindItems')['result']).to include('isError' => false)
    end

    it 'warns that a change may be applied when the answer has no result' do
      expect(error_text(call_tool('FindItems', { title: 'no result' })['result'])).to include('may already be applied')
    end

    it 'says that nothing changed when the call was never sent' do
      listed_tools
      things.break_startup
      expect(error_text(call_tool('FindItems')['result'])).to include('Nothing was changed')
      expect(things.calls).to be_empty
    end

    context 'with a short timeout' do
      let(:timeout) { 1 }

      it 'stops a call that stalls halfway through its answer, and its process' do
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        text = error_text(call_tool('FindItems', { title: 'stall' })['result'])
        expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
        expect(text).to include('timed out').and include('may already be applied')
        expect { Process.kill(0, things.calls.first['pid']) }.to raise_error(Errno::ESRCH)
      end
    end

    it 'answers 503 while Things is missing and recovers when it is back' do
      things.uninstall
      expect(rpc('tools/list')['error']['message']).to include('Things 3.26 or later')
      expect(last_response.status).to eq(503)

      things.install
      expect(listed_tools).to include('FindItems')
    end

    it 'answers 503 when Things cannot list its tools' do
      things.update do |source|
        source.sub('result: result }', "result: result, error: ({ code: -32603, message: 'broken' } if result&.key?(:tools)) }")
      end
      expect(rpc('tools/list')['error']['message']).to include('Could not reach Things')
      expect(last_response.status).to eq(503)
    end

    it 'keeps arguments out of the log' do
      call_tool('add_task', { title: 'private title' })
      call_tool('FindItems', { title: 'crash', notes: 'private notes' })
      expect(log.string).to include('add_task').and include('FindItems')
      expect(log.string).not_to include('private')
    end
  end

  it 'reads the tools again after a Things update' do
    expect(listed_tools['FindItems']['description']).to eq('Finds items.')
    things.update { |source| source.sub('Finds items.', 'Finds more items.') }
    expect(listed_tools['FindItems']['description']).to eq('Finds more items.')
  end
end
