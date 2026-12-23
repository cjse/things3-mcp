# Things 3 remote MCP

Use [Things 3](https://culturedcode.com/things/) from claude.ai and the Claude
mobile app. Things for Mac has a built-in MCP server, but only apps on the same
Mac can reach it. This project runs on a Mac that stays on, adds HTTP and OAuth
2.1 in front of that server, and passes tool calls through to it.

```
claude.ai, Claude mobile  ->  your tunnel (HTTPS)  ->  this server  ->  Things
```

This is an unofficial project. It is not affiliated with Cultured Code, who make
Things.

## Do you need this?

| You want to | Use |
|---|---|
| Use Things from AI apps on the same Mac | [Things' own server](https://culturedcode.com/things/support/articles/8842121/), without this project |
| Only add to-dos when you are away from the Mac | The Things cloud MCP (beta), described on the same page |
| Read and change to-dos from claude.ai or your phone | This project |

## Quick start

You need:

- A Mac that stays on and logged in, with Things 3.26 or later. Things opens on
  demand.
- Ruby 4.0.10. If you have [mise](https://mise.jdx.dev), `bin/setup` installs it.
- A public HTTPS URL that forwards to port 9292 on that Mac, for example with
  Cloudflare Tunnel or Tailscale Funnel.

1. On the Mac, as the user that runs Things:

   ```bash
   git clone https://github.com/cjse/things3-mcp.git ~/things3-mcp
   cd ~/things3-mcp
   bin/setup --public-url https://things.example.com
   ```

   This starts the server, keeps it running with launchd, and prints a login
   password and a static token. Store both in your password manager.

2. Point your tunnel at `http://localhost:9292`.
3. In claude.ai, open Customize > Connectors > Add custom connector and enter
   `https://things.example.com/mcp`. The sign-in page asks for the login
   password from step 1.
4. Ask Claude what is on your Today list.

[deploy/README.md](deploy/README.md) covers the tunnel, Claude Code, and the
commands that manage the server.

## Security

- Anyone with the login password or the static token can read, change, and
  permanently delete everything in Things. Use the secrets that `bin/setup`
  generates. If a secret or a signed-in device is lost, run `bin/rotate-secrets`
  to replace both and sign out every client.
- `DeleteItems` cannot be undone. It is marked as destructive, so clients can ask
  before they call it, but this server does not ask. Don't choose "Always allow"
  for it.
- The to-dos that a client reads are sent to that AI service.
- A to-do can hold text that someone else wrote, for example from an email, and
  that text can try to make the AI do something. Let your client ask before it
  changes or deletes anything.
- To let clients read but not change anything, set `MCP_READ_ONLY=true` in `.env`
  and run `bin/restart`.
- OAuth sign-in only accepts claude.ai and clients on your own computer, such as
  Claude Code.
- The server listens on `127.0.0.1` only. The tunnel handles HTTPS.

## Tools

The tools, their schemas, and their results come from Things.

| Tool | What it does |
|---|---|
| `FindItems` | Find to-dos, projects, headings, areas, and tags |
| `GetListContents` | Read a built-in list, project, area, or tag |
| `CreateOrUpdateItems` | Create and change items, including checklists, and move them to the Trash |
| `ReorderItems` | Change the order of items |
| `DuplicateItems` | Duplicate to-dos, projects, and headings |
| `CreateNextCopiesOfRepeatingItems` | Create the next copy of a repeating to-do or project |
| `DeleteItems` | Delete items permanently |

The other native tools are hidden, and calls to them are rejected. They control
windows, selection, and settings on the Mac.

With `MCP_READ_ONLY=true`, only `FindItems` and `GetListContents` are available.

## Updating

On the Mac that runs the server, from the checkout:

```bash
git pull --ff-only
bin/restart   # installs missing Ruby and gems first
bin/check     # makes a real call to Things through the server
```

## Development

Found a security problem? See [SECURITY.md](SECURITY.md).

```bash
bundle install
bundle exec rspec
```

The specs use a fake `thingscli`, so they never touch Things.

- `lib/things3_mcp/native_server.rb` runs `thingscli mcp`, one process per
  request.
- `lib/things3_mcp/server.rb` picks the exposed tools and passes calls through.
- `lib/things3_mcp/http/` serves MCP over Streamable HTTP at `/mcp`.
- `lib/things3_mcp/oauth/` holds OAuth 2.1 with PKCE, dynamic client
  registration, and refresh token rotation.

Built with the official [`mcp`](https://github.com/modelcontextprotocol/ruby-sdk)
Ruby gem. Started from [things3-mcp-ruby](https://github.com/mattsafaii/things3-mcp-ruby)
by mattsafaii.

## License

[MIT](LICENSE)
