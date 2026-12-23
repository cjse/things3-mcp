# frozen_string_literal: true

module Things3Mcp
  module Oauth
    # Counts wrong passwords from all clients together. Behind the proxy they
    # share one address, and anyone can register a new client.
    class FailureLimit
      MAX = 10
      WINDOW = 60

      def initialize
        @lock = Mutex.new
        @failures = []
      end

      def record
        @lock.synchronize { @failures << now }
      end

      # Seconds until the next attempt is allowed, or nil when it already is.
      def retry_after
        @lock.synchronize do
          @failures.shift while @failures.any? && @failures.first <= now - WINDOW
          (@failures[-MAX] + WINDOW - now).ceil if @failures.size >= MAX
        end
      end

      private

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
