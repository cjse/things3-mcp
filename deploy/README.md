# Running things3-mcp as a service

This guide runs the HTTP server under launchd on a Mac that keeps Things 3
open, and puts a TLS-terminating proxy in front of it so Claude Code, claude.ai,
Claude Desktop, and the Claude mobile app can reach it.

Things needs a logged-in GUI session. A pure SSH login is not enough. Turn on
automatic login for the user that runs Things, and keep that user logged in.
Things opens on its own when the first call arrives.

## 1. Set up

As the user that runs Things:

```bash
git clone https://github.com/cjse/things3-mcp.git ~/things3-mcp
cd ~/things3-mcp
bin/setup --public-url https://things.example.com
```

`bin/setup` installs Ruby through mise if mise is present, installs the gems,
writes `.env` with a fresh login password and static token, installs the
launchd agent, starts it, and makes one call to Things.

Store the two secrets it prints in your password manager. Run it again any
time; it keeps an existing `.env`.

The public URL must be the one clients will type. The OAuth issuer and the MCP
resource URL (`MCP_PUBLIC_URL/mcp`) derive from it. To change it later, edit
`.env` and run `bin/restart`.

## 2. Manage

| Command | What it does |
|---|---|
| `bin/status` | Agent, local port, public URL, and whether Things has an MCP server. Exit 1 if any check fails |
| `bin/check` | Finds the areas through the server with the static token |
| `bin/logs` | Follows `log/http.log` |
| `bin/restart` | After a `git pull` or an `.env` change. Installs missing Ruby and gems first |
| `bin/stop`, `bin/start` | Unload and load the agent |
| `bin/rotate-secrets` | Replaces the login password and the static token, and signs out every client |
| `bin/uninstall` | Removes the agent. `--purge` also deletes `.env`, `data/`, and `log/` |

## 3. Put a TLS proxy in front

Puma listens on `127.0.0.1:9292` only. Any proxy that terminates TLS and
forwards to that port works. Two that need no open router port:

- Cloudflare Tunnel: `cloudflared tunnel --url http://localhost:9292` for a
  quick test, or a named tunnel with an ingress rule for your hostname. Works
  behind CGNAT. A quick tunnel gets a new URL every time it starts, so set
  `MCP_PUBLIC_URL` in `.env` to that URL and run `bin/restart`.
- Tailscale Funnel: `tailscale funnel --bg 9292`. The public URL is
  `https://<machine>.<tailnet>.ts.net`.

## 4. Connect clients

Claude Code, with OAuth:

```bash
claude mcp add --transport http things https://things.example.com/mcp
```

Claude Code, with the static token (no browser step):

```bash
claude mcp add --transport http things https://things.example.com/mcp \
  --header "Authorization: Bearer $MCP_AUTH_TOKEN"
```

claude.ai, Claude Desktop, and the mobile app: Customize > Connectors > Add
custom connector. Enter `https://things.example.com/mcp`. Keep authentication
on "Always required" and let Claude register a client automatically. On
connect, a small page asks for `MCP_LOGIN_PASSWORD`.

## What is exposed

- `/.well-known/*`, `/register`, `/authorize`, `/token`: the OAuth endpoints.
  Anyone can reach them. After 10 wrong passwords in a minute, sign-in stops for
  up to a minute. Clients that are already signed in keep working.
- `/mcp`: the MCP endpoint. Every request needs a valid OAuth access token or
  the static token. No data path is reachable without a token.
- `data/oauth.json` holds clients that someone signed in with, SHA-256 hashes of
  tokens, and a salted hash of the login password. Back it up with the Mac if you
  want connections to survive a rebuild.

## If a secret or a device is lost

Run `bin/rotate-secrets`. It ends every session, so each client has to connect
again. A login password that you change by hand in `.env` does the same after
`bin/restart`. A changed static token only affects the clients that use it.
