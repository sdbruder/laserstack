# Coding agents and MCP

Laser Stack ships a local [MCP](https://modelcontextprotocol.io) server and an
installer that puts the skill, rules and MCP config where coding agents read
them. It is local and stdio-only: no account, no token, no network listener.
The only prerequisite is `python3` with its standard library.

## Machine-readable state

```
laser list --json        # projects: url, driver, php, services, octane, port, marker
laser status --json      # containers, active profiles, HTTPS, TLS, dashboard URL
laser diagnose --json    # issues with code, message and hint; exit 1 when present
```

`laser diagnose` checks Docker, the projects directory, unknown PHP series,
unknown services in `.laserstack`, a missing TLS certificate, exited or
unhealthy containers and host ports 80/443 held by another stack or process.
Codes: `docker-unavailable`, `projects-directory-missing`,
`unknown-php-series`, `unknown-project-php-series`, `unknown-service`,
`tls-missing-certificate`, `container-unhealthy`, `container-exited`,
`port-in-use`.

## Install for an agent

Run inside the project (or at the root of the repository the agent works in):

```
laser agents install --agent claude     # or cursor, codex, copilot, agents
laser agents install --agent claude --no-mcp
laser agents install --agent claude --global
```

| Agent | Files |
|---|---|
| `claude` | `.claude/skills/laserstack/SKILL.md`, `.mcp.json` |
| `cursor` | `.cursor/rules/laserstack.mdc`, `.cursor/mcp.json` |
| `copilot` | `AGENTS.md` block, `.github/mcp.json` |
| `codex` | `AGENTS.md` block, prints `codex mcp add ...` |
| `agents` | `AGENTS.md` block, `.mcp.json` (default without a TTY) |

The MCP entry merges into an existing config and keeps other servers. `--global`
with `--agent claude` writes the skill to `~/.claude` and prints the
`claude mcp add --scope user` command. `laser agent-rules` prints the `AGENTS.md`
block without writing anything. Without a TTY, `agents` is the default target.

The MCP entry starts the server as:

```
/absolute/path/to/laserstack/laser mcp
```

A client can start the same server without the installer:

```json
{
  "mcpServers": {
    "laserstack": {
      "command": "/absolute/path/to/laserstack/laser",
      "args": ["mcp"]
    }
  }
}
```

To enable the gated `run` tool, add
`"env": { "LASER_MCP_ALLOW_RUN": "1" }` to that entry. The server locates the
checkout through `LASERSTACK_HOME`, `LASERSTACK_DIR`, `--stack`, the current
directory when it contains `laser`, or `~/src/laserstack`.

## MCP server (`laser mcp`)

Stdio JSON-RPC 2.0, protocol 2025-06-18 (also accepts 2025-03-26 and
2024-11-05). Tools carry MCP annotations; mutating tools are marked destructive
so clients can ask before running them.

### Read-only tools

- `list_projects` — projects of the stack: name, URL, driver, PHP, services,
  Octane, port, marker path.
- `stack_status` — the `laser status --json` object.
- `project_info` — one project: driver, URL, `.laserstack` values, vhost paths
  and whether they exist.
- `project_logs` — tail a service container log (`service` default `app`,
  `lines` default 100, max 5000; optional `project` validated against
  `PROJECTS_DIRECTORY`).
- `versions` — tool versions baked into the running app image.
- `diagnose` — the `laser diagnose --json` object.
- `get_url` — dashboard URL and, when a project is given, its URL. Never opens
  a browser.

### Change tools

- `stack_up` — `laser up` detached, optional `services`, `rebuild`, `recreate`.
  Always sets `LASER_UP_NO_DASHBOARD=1`: an agent start never opens a browser.
  `laser up` itself also opens the dashboard only when stdin and stdout are
  terminals.
- `stack_down` — `laser down`; volumes stay.
- `stack_restart` — `laser restart`, optional `services`.
- `set_project_php` — set `PHP_VERSION` in `.laserstack`, or `default`.
- `set_project_services` — set `SERVICES` in `.laserstack` with an exact
  `services` list, or `add` / `remove` lists.
- `set_project_octane` — turn `OCTANE=frankenphp` on or off.
- `scan` — regenerate vhosts and reload nginx.

`set_project_*` call `laser use`, which starts the stack when it is needed and
runs `laser scan`.

### `run` (gated)

`run` executes `artisan`, `composer`, `php`, `node`, `npm` or `test` inside a
project container. It is disabled unless the MCP server process has
`LASER_MCP_ALLOW_RUN=1` in its environment and every call passes
`confirm: true`. Destructive artisan subcommands are always denied:
`migrate:fresh`, `migrate:reset`, `migrate:refresh`, `migrate:rollback`,
`db:wipe`, `schema:drop`, `db:drop`, `queue:flush`.

To enable it, add the variable to the MCP server entry, for example in
`.mcp.json` (the `laser agents install` entry omits it until you add it):

```json
{
  "mcpServers": {
    "laserstack": {
      "command": "/path/to/laserstack/laser",
      "args": ["mcp"],
      "env": { "LASER_MCP_ALLOW_RUN": "1" }
    }
  }
}
```

## Skill and rules

- `skills/laserstack/SKILL.md` in the repository is the skill installed for
  Claude Code and Cursor. It covers the CLI, `.laserstack`, URLs, MCP tools and
  safety rules.
- `agents/AGENTS.laserstack.md` is the block installed into `AGENTS.md` and
  printed by `laser agent-rules`.
- `llms.txt` on the site summarizes the stack in the `llms.txt` convention.

## Notes

- The server locates the stack from `LASERSTACK_HOME`, `LASERSTACK_DIR`,
  `--stack`, the current directory when it contains `laser`, or
  `~/src/laserstack`.
- The server speaks stdio JSON-RPC 2.0 only. It never listens on a socket and
  never opens a browser: `get_url` returns URLs, and `stack_up` suppresses the
  dashboard.
- Project names are validated as direct children of `PROJECTS_DIRECTORY`; paths
  such as `../..` are rejected.
- The server does not read `.env` values or passwords itself; container logs are
  what the application printed, so they can contain whatever the app logs.
- `laser status --json` embeds the `docker compose ps -a --format json` objects
  of the project's containers (including image, mounts and labels).
- MCP requires no OAuth: the trust boundary is the local user who started the
  agent. Keep the server on stdio; do not expose it on a network socket.
