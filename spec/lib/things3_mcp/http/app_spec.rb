require 'spec_helper'
require 'rack/test'
require 'tmpdir'
require 'things3_mcp/http/app'

RSpec.describe Things3Mcp::Http::App do
  include Rack::Test::Methods

  let(:tmpdir) { Dir.mktmpdir }
  let(:config) do
    Things3Mcp::Http::Config.new(public_url: 'https://mac.example.ts.net', login_password: password,
                                 auth_token: 'static-token-for-specs', data_dir: tmpdir)
  end
  let(:password) { 'correct horse battery' }
  let(:store) { open_store }
  let(:things) { FakeThings.new(tmpdir) }
  let(:app) { described_class.build(config: config, store: store, native: things.native) }
  let(:redirect_uri) { 'https://claude.ai/api/mcp/auth_callback' }
  let(:verifier) { 'a' * 50 }
  let(:challenge) { Things3Mcp::Oauth::Helpers.base64url(Digest::SHA256.digest(verifier)) }

  before { header 'Host', 'mac.example.ts.net' }

  after { FileUtils.rm_rf(tmpdir) }

  def open_store(password: self.password)
    Things3Mcp::Oauth::Store.new(File.join(tmpdir, 'oauth.json'), password: password)
  end

  def register(client_name: 'Claude')
    post '/register', JSON.generate(redirect_uris: [redirect_uri, 'https://evil.example/cb'], client_name: client_name),
         'CONTENT_TYPE' => 'application/json'
    expect(last_response.status).to eq(201)
    JSON.parse(last_response.body)
  end

  def authorize(client_id, password: self.password, state: 'xyz')
    post '/authorize', {
      client_id: client_id, redirect_uri: redirect_uri, response_type: 'code',
      code_challenge: challenge, code_challenge_method: 'S256', state: state, scope: 'things',
      resource: config.mcp_url, password: password
    }
  end

  def exchange(client_id, code, code_verifier: verifier)
    post '/token', { grant_type: 'authorization_code', code: code, client_id: client_id,
                     redirect_uri: redirect_uri, code_verifier: code_verifier }
    JSON.parse(last_response.body)
  end

  def refresh(client_id, refresh_token)
    post '/token', { grant_type: 'refresh_token', refresh_token: refresh_token, client_id: client_id }
    JSON.parse(last_response.body)
  end

  def sign_in(client_id = register['client_id'])
    authorize(client_id)
    exchange(client_id, URI.decode_www_form(URI(last_response.headers['location']).query).to_h['code'])
  end

  def mcp_call(token)
    post '/mcp', JSON.generate(jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'FindItems', arguments: { title: 'Home' } }),
         'CONTENT_TYPE' => 'application/json', 'HTTP_ACCEPT' => 'application/json, text/event-stream',
         'HTTP_AUTHORIZATION' => "Bearer #{token}"
  end

  describe 'metadata' do
    it 'serves protected resource metadata that names the MCP URL' do
      get '/.well-known/oauth-protected-resource'
      body = JSON.parse(last_response.body)
      expect(body['resource']).to eq('https://mac.example.ts.net/mcp')
      expect(body['authorization_servers']).to eq(['https://mac.example.ts.net'])
      get '/.well-known/oauth-protected-resource/mcp'
      expect(last_response.status).to eq(200)
    end

    it 'serves authorization server metadata with PKCE and DCR' do
      get '/.well-known/oauth-authorization-server'
      body = JSON.parse(last_response.body)
      expect(body).to include('issuer' => 'https://mac.example.ts.net', 'token_endpoint' => 'https://mac.example.ts.net/token',
                              'registration_endpoint' => 'https://mac.example.ts.net/register')
      expect(body['code_challenge_methods_supported']).to eq(['S256'])
      expect(body['token_endpoint_auth_methods_supported']).to eq(['none'])
    end
  end

  describe 'registration' do
    it 'keeps only allowed redirect URIs' do
      client = register
      expect(client['redirect_uris']).to eq([redirect_uri])
      expect(client['token_endpoint_auth_method']).to eq('none')
      expect(client).not_to have_key('client_secret')
    end

    it 'rejects clients with no allowed redirect URI' do
      post '/register', JSON.generate(redirect_uris: ['https://evil.example/cb']), 'CONTENT_TYPE' => 'application/json'
      expect(last_response.status).to eq(400)
      expect(JSON.parse(last_response.body)['error']).to eq('invalid_redirect_uri')
    end

    it 'accepts both hosts that Claude may use for its callback' do
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('https://claude.ai/api/mcp/auth_callback')).to be(true)
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('https://claude.com/api/mcp/auth_callback')).to be(true)
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('https://claude.com.evil.example/api/mcp/auth_callback')).to be(false)
    end

    it 'keeps a client on disk only after someone signs in with it' do
      client_id = register['client_id']
      expect(open_store.client(client_id)).to be_nil
      authorize(client_id)
      expect(open_store.client(client_id)).to include('client_name' => 'Claude')
    end

    it 'forgets the oldest unused clients instead of growing without limit' do
      signed_in = register['client_id']
      authorize(signed_in)
      oldest = register['client_id']
      Things3Mcp::Oauth::Store::MAX_PENDING_CLIENTS.times { store.register_client(redirect_uris: [redirect_uri]) }
      expect(store.client(oldest)).to be_nil
      expect(store.client(signed_in)).not_to be_nil
    end

    it 'shortens long client names and refuses large bodies' do
      client_id = register(client_name: 'A' * 1000)['client_id']
      expect(store.client(client_id)['client_name'].size).to be <= 100

      post '/register', JSON.generate(redirect_uris: [redirect_uri], client_name: 'A' * 100_000), 'CONTENT_TYPE' => 'application/json'
      expect(last_response.status).to eq(413)
    end

    it 'accepts Claude Code loopback URIs with any port' do
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('http://localhost:3118/callback')).to be(true)
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('http://127.0.0.1:65000/callback')).to be(true)
      expect(Things3Mcp::Oauth::Register.allowed_redirect?('http://localhost.evil.com/callback')).to be(false)
    end
  end

  describe 'authorization' do
    it 'renders the consent page with the client name and redirect host' do
      client_id = register['client_id']
      get '/authorize', client_id: client_id, redirect_uri: redirect_uri, response_type: 'code',
                        code_challenge: challenge, code_challenge_method: 'S256', state: 's'
      expect(last_response.status).to eq(200)
      expect(last_response.body).to include('Claude').and include('claude.ai').and include('name="state" value="s"')
    end

    it 'cannot be shown inside another page' do
      get '/authorize', client_id: register['client_id'], redirect_uri: redirect_uri, response_type: 'code',
                        code_challenge: challenge, code_challenge_method: 'S256'
      expect(last_response.headers['content-security-policy']).to include("frame-ancestors 'none'")
      expect(last_response.headers['x-frame-options']).to eq('DENY')
    end

    it 'stops checking passwords after too many wrong ones, and signed-in clients keep working' do
      tokens = sign_in
      client_id = register['client_id']
      Things3Mcp::Oauth::FailureLimit::MAX.times { authorize(client_id, password: 'nope') }
      expect(last_response.status).to eq(401)

      authorize(client_id)
      expect(last_response.status).to eq(429)
      expect(last_response.headers['retry-after'].to_i).to be_between(1, Things3Mcp::Oauth::FailureLimit::WINDOW)

      mcp_call(tokens['access_token'])
      expect(last_response.status).to eq(200)

      allow(Process).to receive(:clock_gettime).and_wrap_original { |m, *args| m.call(*args) + Things3Mcp::Oauth::FailureLimit::WINDOW }
      authorize(client_id)
      expect(last_response.status).to eq(302)
    end

    it 'refuses an unregistered redirect URI without redirecting' do
      client_id = register['client_id']
      get '/authorize', client_id: client_id, redirect_uri: 'https://evil.example/cb', response_type: 'code',
                        code_challenge: challenge, code_challenge_method: 'S256'
      expect(last_response.status).to eq(400)
      expect(last_response.headers['location']).to be_nil
    end

    it 'redirects with an error when PKCE is missing' do
      client_id = register['client_id']
      get '/authorize', client_id: client_id, redirect_uri: redirect_uri, response_type: 'code', state: 's'
      expect(last_response.status).to eq(302)
      expect(last_response.headers['location']).to eq("#{redirect_uri}?error=invalid_request&state=s")
    end

    it 'rejects a wrong password and does not issue a code' do
      client_id = register['client_id']
      authorize(client_id, password: 'nope')
      expect(last_response.status).to eq(401)
      expect(last_response.body).to include('Wrong password')
    end
  end

  describe 'the full code flow' do
    it 'issues tokens, guards /mcp, rotates refresh tokens, and rejects reuse' do
      client_id = register['client_id']

      authorize(client_id)
      expect(last_response.status).to eq(302)
      location = URI(last_response.headers['location'])
      query = URI.decode_www_form(location.query).to_h
      expect(location.to_s).to start_with(redirect_uri)
      expect(query['state']).to eq('xyz')
      code = query['code']

      tokens = exchange(client_id, code)
      expect(last_response.status).to eq(200)
      expect(last_response.headers['cache-control']).to eq('no-store')
      expect(tokens).to include('token_type' => 'Bearer', 'expires_in' => 3600, 'scope' => 'things')

      # code is single use
      expect(exchange(client_id, code)['error']).to eq('invalid_grant')

      mcp_call(tokens['access_token'])
      expect(last_response.status).to eq(200)
      expect(JSON.parse(last_response.body).dig('result', 'structuredContent', 'echo', 'title')).to eq('Home')

      post '/token', { grant_type: 'refresh_token', refresh_token: tokens['refresh_token'], client_id: client_id }
      rotated = JSON.parse(last_response.body)
      expect(rotated['access_token']).not_to eq(tokens['access_token'])
      expect(rotated['refresh_token']).not_to eq(tokens['refresh_token'])

      post '/token', { grant_type: 'refresh_token', refresh_token: tokens['refresh_token'], client_id: client_id }
      expect(JSON.parse(last_response.body)['error']).to eq('invalid_grant')

      mcp_call(rotated['access_token'])
      expect(last_response.status).to eq(200)
    end

    it 'rejects a wrong PKCE verifier' do
      client_id = register['client_id']
      authorize(client_id)
      code = URI.decode_www_form(URI(last_response.headers['location']).query).to_h['code']
      expect(exchange(client_id, code, code_verifier: 'b' * 50)['error']).to eq('invalid_grant')
    end

    it 'survives a restart because tokens are persisted as hashes' do
      client_id = register['client_id']
      authorize(client_id)
      code = URI.decode_www_form(URI(last_response.headers['location']).query).to_h['code']
      access = exchange(client_id, code)['access_token']
      on_disk = File.read(File.join(tmpdir, 'oauth.json'))
      expect(on_disk).not_to include(access)
      expect(on_disk).to include(Digest::SHA256.hexdigest(access))

      expect(open_store.access_token(access)).not_to be_nil
    end
  end

  describe 'ending sessions' do
    it 'signs a client out when an old refresh token comes back later' do
      client_id = register['client_id']
      first = sign_in(client_id)
      second = refresh(client_id, first['refresh_token'])
      other = sign_in

      later = Time.now + Things3Mcp::Oauth::Store::REUSE_GRACE + 1
      allow(Time).to receive(:now).and_return(later)
      expect(refresh(client_id, first['refresh_token'])['error']).to eq('invalid_grant')

      expect(refresh(client_id, second['refresh_token'])['error']).to eq('invalid_grant')
      mcp_call(second['access_token'])
      expect(last_response.status).to eq(401)
      mcp_call(other['access_token'])
      expect(last_response.status).to eq(200)
    end

    it 'keeps a client signed in when two of its processes refresh at the same time' do
      client_id = register['client_id']
      first = sign_in(client_id)
      second = refresh(client_id, first['refresh_token'])
      expect(refresh(client_id, first['refresh_token'])['error']).to eq('invalid_grant')
      expect(refresh(client_id, second['refresh_token'])).to include('access_token')
    end

    it 'signs everyone out when the password changes, but keeps their registration' do
      client_id = register['client_id']
      access = sign_in(client_id)['access_token']
      changed = open_store(password: 'another long password')
      expect(changed.access_token(access)).to be_nil
      expect(changed.client(client_id)).not_to be_nil
      expect(open_store.access_token(access)).to be_nil
    end

    it 'keeps sessions from a file that does not record the password' do
      access = sign_in['access_token']
      path = File.join(tmpdir, 'oauth.json')
      File.write(path, JSON.generate(JSON.parse(File.read(path)).except('password_digest')))
      expect(open_store.access_token(access)).not_to be_nil
      expect(open_store(password: 'another long password').access_token(access)).to be_nil
    end
  end

  describe 'malformed requests' do
    it 'answers 400' do
      ['[]', 'null', '{', '{"redirect_uris":{"a":1}}'].each do |body|
        post '/register', body, 'CONTENT_TYPE' => 'application/json'
        expect(last_response.status).to eq(400), body
      end
      post '/token', 'grant_type=%', 'CONTENT_TYPE' => 'application/x-www-form-urlencoded'
      expect(last_response.status).to eq(400)
      post '/token', { grant_type: 'authorization_code', code: 'x', code_verifier: ['x'] }
      expect(last_response.status).to eq(400)
      get '/authorize', client_id: register['client_id'], redirect_uri: redirect_uri, response_type: 'code',
                        code_challenge: ['x'], code_challenge_method: 'S256'
      expect(last_response.status).to eq(400)
    end

    it 'answers 404 for an unknown path' do
      get '/nope'
      expect(last_response.status).to eq(404)
      get '/'
      expect(last_response.status).to eq(200)
    end
  end

  describe '/mcp guard' do
    it 'returns 401 with a resource_metadata pointer when no token is given' do
      post '/mcp', '{}', 'CONTENT_TYPE' => 'application/json'
      expect(last_response.status).to eq(401)
      expect(last_response.headers['www-authenticate']).to eq(
        'Bearer resource_metadata="https://mac.example.ts.net/.well-known/oauth-protected-resource", scope="things"'
      )
    end

    it 'accepts the static token' do
      mcp_call('static-token-for-specs')
      expect(last_response.status).to eq(200)
    end

    it 'rejects an unknown token' do
      mcp_call('static-token-for-specS')
      expect(last_response.status).to eq(401)
      expect(things.calls).to be_empty
    end

    it 'rejects an unexpected Host header' do
      header 'Host', 'evil.example'
      mcp_call('static-token-for-specs')
      expect(last_response.status).to eq(403)
    end
  end

  describe 'config' do
    def config_with(**settings)
      Things3Mcp::Http::Config.new(public_url: 'https://x.example', login_password: password, data_dir: tmpdir, **settings)
    end

    it 'requires a login password and a token that are hard to guess' do
      expect { config_with(login_password: ' ') }.to raise_error(ArgumentError, /MCP_LOGIN_PASSWORD/)
      expect { config_with(login_password: 'short') }.to raise_error(ArgumentError, /MCP_LOGIN_PASSWORD.*16/)
      expect { config_with(auth_token: 'short') }.to raise_error(ArgumentError, /MCP_AUTH_TOKEN.*16/)
      expect(config_with(auth_token: '').auth_token).to be_nil
    end

    it 'accepts plain http only on this computer' do
      expect { config_with(public_url: 'http://things.example.com') }.to raise_error(ArgumentError, /https/)
      expect(config_with(public_url: 'http://127.0.0.1:9292').host).to eq('127.0.0.1')
      expect(config_with(public_url: 'http://localhost:9292/').public_url).to eq('http://localhost:9292')
    end
  end
end
