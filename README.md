# Things3 MCP Server

Reach the MCP server that ships with Things 3 from claude.ai, the Claude mobile
app, and other remote clients. Things' own server only talks to apps on the same
Mac. This project runs on an always-on Mac, adds HTTP and OAuth 2.1, and passes
tool calls through to Things.

Built with the official [`mcp`](https://github.com/modelcontextprotocol/ruby-sdk)
Ruby gem. Started from [things3-mcp-ruby](https://github.com/mattsafaii/things3-mcp-ruby)
by mattsafaii.

## Tools

The tools, their schemas, and their results come from Things. See
[Using AI Apps with Things](https://culturedcode.com/things/support/articles/8842121/).

| Tool | What it does |
|---|---|
| `FindItems` | Find to-dos, projects, headings, areas, and tags |
| `GetListContents` | Read a built-in list, project, area, or tag |
| `CreateOrUpdateItems` | Create and change items, including checklists, and move them to the Trash |
| `ReorderItems` | Change the order of items |
| `DuplicateItems` | Duplicate to-dos, projects, and headings |
| `CreateNextCopiesOfRepeatingItems` | Create the next copy of a repeating to-do or project |
| `DeleteItems` | Delete items permanently. This cannot be undone |

`DeleteItems` is marked as destructive, so clients can ask before they call it.
This server does not ask.

The other native tools are hidden, and calls to them are rejected. They control
windows, selection, and settings on the Mac.

## Requirements

- macOS with Things 3.26 or later, and a logged-in GUI session. Things opens on
  demand.
- Ruby 4.0.10 (`.ruby-version`), Bundler

```bash
bundle install
```

On the Mac itself, clients can use Things' server directly:

```bash
claude mcp add things -- /Applications/Things3.app/Contents/MacOS/thingscli mcp
```

## Remote use over HTTP

`bin/things3-mcp-http` runs Puma on `127.0.0.1:9292` with:

- MCP Streamable HTTP at `/mcp`
- OAuth 2.1 (PKCE, dynamic client registration, refresh token rotation) at
  `/.well-known/*`, `/register`, `/authorize`, and `/token`, guarded by one
  password (`MCP_LOGIN_PASSWORD`)
- an optional static bearer token (`MCP_AUTH_TOKEN`) for Claude Code

Puma never listens on a public interface. Put a reverse proxy that terminates
TLS in front of it.

```bash
bin/setup --public-url https://things.example.com   # .env, launchd agent, first call
bin/status | bin/check | bin/logs | bin/restart | bin/stop | bin/uninstall
```

See [deploy/README.md](deploy/README.md) for the details, the proxy, and
connecting Claude Code and claude.ai.

### Updating a running server

Merging to `main` does not deploy anything. On the Mac that runs the server,
as the user that runs Things, from the checkout:

```bash
git pull --ff-only
bin/restart   # installs missing Ruby and gems first
bin/check     # makes a real call to Things through the server
```

## Development

```bash
bundle exec rspec
```

The specs use a fake `thingscli`, so they never touch Things.

Layout:

- `lib/things3_mcp/native_server.rb` runs `thingscli mcp`, one process per
  request.
- `lib/things3_mcp/server.rb` picks the exposed tools and passes calls through.
- `lib/things3_mcp/oauth/` and `lib/things3_mcp/http/` hold the HTTP server.

## License

MIT
