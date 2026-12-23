# Shared by the bin/ service scripts. Source it, do not run it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LABEL="com.things3mcp.http"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SERVICE="gui/$(id -u)/$LABEL"
ENV_FILE="$ROOT/.env"
LOG_FILE="$ROOT/log/http.log"
THINGSCLI="/Applications/Things3.app/Contents/MacOS/thingscli"

# The agent and these scripts find Ruby the same way: version-manager shims first.
export PATH="$HOME/.local/share/mise/shims:$HOME/.rbenv/shims:/opt/homebrew/bin:/usr/local/bin:$PATH"
# mise ignores .ruby-version unless this is set.
export MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=ruby

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Accepts what dotenv accepts: spaces around =, a leading export, and quotes.
env_get() {
  { sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$1[[:space:]]*=[[:space:]]*//p" "$ENV_FILE" 2>/dev/null || true; } |
    tail -1 | sed -E "s/[[:space:]]+\$//; s/^\"(.*)\"\$/\\1/; s/^'(.*)'\$/\\1/"
}
# Reads KEY=value lines from stdin and puts them in .env, all or none.
env_update() {
  ruby -e '
    path = ARGV.first
    text = File.read(path)
    $stdin.each_line(chomp: true) do |line|
      key = line[/\A[^=]+/]
      text.gsub!(/^[ \t]*(export[ \t]+)?#{key}[ \t]*=.*$/) { line } || text.concat("\n", line, "\n")
    end
    File.write("#{path}.new", text, perm: 0o600)
    File.rename("#{path}.new", path)
  ' "$ENV_FILE"
}
new_secret() { openssl rand -base64 32; }
port() { local p; p="$(env_get PORT)"; echo "${p:-9292}"; }
public_url() { local u; u="$(env_get MCP_PUBLIC_URL)"; echo "${u:-http://127.0.0.1:$(port)}"; }
local_url() { echo "http://127.0.0.1:$(port)"; }

agent_loaded() { launchctl print "$SERVICE" &>/dev/null; }
agent_pid() { { launchctl print "$SERVICE" 2>/dev/null || true; } | awk '$1 == "pid" { print $3 }'; }

http_code() { curl -s -o /dev/null -m "${2:-5}" -w '%{http_code}' "$1" 2>/dev/null || true; }

wait_for_server() {
  local i
  for i in $(seq 1 30); do
    [ "$(http_code "$(local_url)/mcp")" = 401 ] && return 0
    sleep 1
  done
  return 1
}

install_dependencies() {
  local want have
  if command -v mise &>/dev/null; then
    mise install --quiet
  fi
  want="$(cat .ruby-version)"
  have="$(ruby -e 'print RUBY_VERSION' 2>/dev/null || true)"
  [ "$have" = "$want" ] || die "need Ruby $want, found '${have:-none}'. Install it with mise or rbenv, then rerun."
  bundle check >/dev/null 2>&1 || bundle install --quiet
}

# Stops here, with the reason, if the server would refuse to start.
check_config() {
  bundle exec ruby -Ilib -e '
    require "dotenv"
    require "things3_mcp/http/config"
    begin
      Things3Mcp::Http::Config.from_env(Dotenv.parse(".env"))
    rescue ArgumentError => e
      abort "error: #{e.message}"
    end
  '
}

write_plist() {
  mkdir -p "$(dirname "$PLIST")" "$ROOT/log"
  sed "s#/Users/YOU/things3-mcp#$ROOT#g; s#/Users/YOU#$HOME#g" "$ROOT/deploy/$LABEL.plist" > "$PLIST"
}
