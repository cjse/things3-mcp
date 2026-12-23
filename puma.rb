# frozen_string_literal: true

# Puma reads this file before config.ru, so .env has to be loaded here.
require 'dotenv/load'

# Puma binds to localhost only. Tailscale (or another proxy) terminates TLS.
bind "tcp://127.0.0.1:#{ENV.fetch('PORT', '9292')}"
workers 0
threads 1, 4
environment ENV.fetch('RACK_ENV', 'production')
# The same limit as the mcp gem has for one MCP request.
http_content_length_limit 4 * 1024 * 1024
