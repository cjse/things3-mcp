# frozen_string_literal: true

require 'json'
require 'digest'
require 'openssl'
require 'securerandom'
require 'fileutils'

module Things3Mcp
  module Oauth
    # Persists OAuth clients, codes, and tokens in one JSON file. Only hashes of
    # secrets touch disk. All access goes through one lock.
    class Store
      CODE_TTL = 5 * 60
      ACCESS_TTL = 60 * 60
      REFRESH_TTL = 30 * 24 * 60 * 60
      SESSION_TABLES = %w[codes access_tokens refresh_tokens].freeze

      # Anyone can register a client. Until someone signs in with it, it only
      # lives in memory, and the oldest ones make room for new ones.
      MAX_PENDING_CLIENTS = 5_000

      def initialize(path, password:)
        @path = path
        @lock = Mutex.new
        @pending_clients = {}
        @data = load
        end_sessions_if_password_changed(password)
      end

      # -- clients ---------------------------------------------------------------

      def register_client(redirect_uris:, client_name: nil)
        id = SecureRandom.urlsafe_base64(16)
        @lock.synchronize do
          @pending_clients[id] = { 'redirect_uris' => redirect_uris, 'client_name' => client_name, 'created_at' => now }
          @pending_clients.shift while @pending_clients.size > MAX_PENDING_CLIENTS
        end
        id
      end

      def client(id)
        read { |d| d['clients'][id] || @pending_clients[id] }
      end

      # -- authorization codes ---------------------------------------------------

      def issue_code(client_id:, redirect_uri:, code_challenge:)
        code = SecureRandom.urlsafe_base64(32)
        write do |d|
          pending = @pending_clients[client_id]
          d['clients'][client_id] ||= pending if pending
          d['codes'][digest(code)] = {
            'client_id' => client_id, 'redirect_uri' => redirect_uri, 'code_challenge' => code_challenge,
            'expires_at' => now + CODE_TTL
          }
        end
        code
      end

      # Removes and returns the code record, or nil when unknown or expired.
      def consume_code(code)
        return unless known?('codes', code)

        write { |d| live(d['codes'].delete(digest(code))) }
      end

      # -- tokens ----------------------------------------------------------------

      def issue_tokens(client_id)
        write { |d| add_tokens(d, client_id) }
      end

      def access_token(token)
        read { |d| live(d['access_tokens'][digest(token)]) }
      end

      # Returns new tokens for a refresh token once, then nil. A used token that
      # comes back doesn't end the session that followed from it, although OAuth
      # 2.1 suggests that. Claude Code processes share one credential, and one of
      # them can hold on to an old refresh token for days.
      def refresh(token, client_id: nil)
        return unless known?('refresh_tokens', token)

        write do |d|
          record = live(d['refresh_tokens'][digest(token)])
          next unless record
          next if client_id && client_id != record['client_id']

          d['refresh_tokens'].delete(digest(token))
          add_tokens(d, record['client_id'])
        end
      end

      private

      def read
        @lock.synchronize { yield @data }
      end

      # Changes a copy, so a failed save leaves memory and disk as they were.
      def write
        @lock.synchronize do
          changed = Marshal.load(Marshal.dump(@data))
          result = yield changed
          prune(changed)
          save(changed)
          @data = changed
          result
        end
      end

      def add_tokens(data, client_id)
        access = SecureRandom.urlsafe_base64(32)
        refresh = SecureRandom.urlsafe_base64(32)
        data['access_tokens'][digest(access)] = { 'client_id' => client_id, 'expires_at' => now + ACCESS_TTL }
        data['refresh_tokens'][digest(refresh)] = { 'client_id' => client_id, 'expires_at' => now + REFRESH_TTL }
        { access_token: access, refresh_token: refresh, expires_in: ACCESS_TTL }
      end

      # Keeps requests with made-up secrets from writing to disk.
      def known?(table, secret)
        read { |d| d[table].key?(digest(secret)) }
      end

      def live(record)
        record if record && record['expires_at'].to_i > now
      end

      def prune(data)
        SESSION_TABLES.each do |table|
          data[table].delete_if { |_, r| r['expires_at'].to_i <= now }
        end
      end

      def end_sessions_if_password_changed(password)
        recorded = @data['password_digest'].to_s
        return if recorded == password_digest(password, recorded.split(':').first.to_s)

        write do |d|
          SESSION_TABLES.each { |table| d[table].clear }
          d['password_digest'] = password_digest(password, SecureRandom.hex(16))
        end
      end

      def password_digest(password, salt)
        hash = OpenSSL::KDF.scrypt(password, salt: salt, N: 2**14, r: 8, p: 1, length: 32)
        "#{salt}:#{hash.unpack1('H*')}"
      end

      def digest(secret)
        Digest::SHA256.hexdigest(secret.to_s)
      end

      def now
        Time.now.to_i
      end

      def empty
        { 'clients' => {}, 'codes' => {}, 'access_tokens' => {}, 'refresh_tokens' => {} }
      end

      def load
        return empty unless File.exist?(@path)

        data = JSON.parse(File.read(@path))
        raise TypeError unless data.is_a?(Hash)

        empty.merge(data)
      rescue JSON::ParserError, TypeError
        broken = "#{@path}.broken"
        File.rename(@path, broken)
        $stderr.puts "[things3-mcp] Could not read #{@path}. Moved it to #{broken}. Every client has to connect again."
        empty
      end

      def save(data)
        FileUtils.mkdir_p(File.dirname(@path))
        tmp = "#{@path}.tmp"
        File.open(tmp, 'w', 0o600) do |file|
          file.write(JSON.pretty_generate(data))
          file.fsync
        end
        File.rename(tmp, @path)
      end
    end
  end
end
