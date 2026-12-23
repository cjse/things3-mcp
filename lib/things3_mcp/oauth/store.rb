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
      REUSE_GRACE = 60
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
          pending = @pending_clients.delete(client_id)
          d['clients'][client_id] = pending if pending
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

      # A session is one sign-in and all the tokens that follow from it.
      def issue_tokens(client_id:, session: SecureRandom.uuid)
        access = SecureRandom.urlsafe_base64(32)
        refresh = SecureRandom.urlsafe_base64(32)
        write do |d|
          record = { 'client_id' => client_id, 'session' => session }
          d['access_tokens'][digest(access)] = record.merge('expires_at' => now + ACCESS_TTL)
          d['refresh_tokens'][digest(refresh)] = record.merge('expires_at' => now + REFRESH_TTL)
        end
        { access_token: access, refresh_token: refresh, expires_in: ACCESS_TTL }
      end

      def access_token(token)
        read { |d| live(d['access_tokens'][digest(token)]) }
      end

      # Returns the token's record once, then nil. A used token that comes back
      # was probably copied, so it ends its session. Within the grace period it
      # doesn't, because two processes of one client can refresh at the same time.
      def consume_refresh_token(token)
        return unless known?('refresh_tokens', token)

        write do |d|
          record = live(d['refresh_tokens'][digest(token)])
          next unless record

          if record['used_at']
            end_session(d, record['session']) if now - record['used_at'] > REUSE_GRACE
            next
          end

          record['session'] ||= SecureRandom.uuid
          record['used_at'] = now
          record
        end
      end

      private

      def read
        @lock.synchronize { yield @data }
      end

      def write
        @lock.synchronize do
          result = yield @data
          prune
          save
          result
        end
      end

      # Keeps requests with made-up secrets from writing to disk.
      def known?(table, secret)
        read { |d| d[table].key?(digest(secret)) }
      end

      def live(record)
        record if record && record['expires_at'].to_i > now
      end

      def prune
        SESSION_TABLES.each do |table|
          @data[table].delete_if { |_, r| r['expires_at'].to_i <= now }
        end
      end

      def end_session(data, session)
        %w[access_tokens refresh_tokens].each do |table|
          data[table].delete_if { |_, r| r['session'] == session }
        end
      end

      # A file from before an upgrade can lack the digest. Its sessions belong to
      # the current password.
      def end_sessions_if_password_changed(password)
        recorded = @data['password_digest']
        return if recorded && recorded == password_digest(password, recorded.split(':').first)

        SESSION_TABLES.each { |table| @data[table].clear } if recorded
        @data['password_digest'] = password_digest(password, SecureRandom.hex(16))
        save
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

        empty.merge(JSON.parse(File.read(@path)))
      rescue JSON::ParserError
        empty
      end

      def save
        FileUtils.mkdir_p(File.dirname(@path))
        tmp = "#{@path}.tmp"
        File.write(tmp, JSON.pretty_generate(@data), perm: 0o600)
        File.rename(tmp, @path)
      end
    end
  end
end
