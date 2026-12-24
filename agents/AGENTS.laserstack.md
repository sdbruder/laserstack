## Laser Stack

This machine runs Laser Stack (local Docker development) for the projects under
`PROJECTS_DIRECTORY`. Use the `laser` CLI (or the `laserstack` MCP tools when
available) instead of raw `docker compose`.

- List projects: `laser list --json`; stack state: `laser status --json`;
  problems: `laser diagnose --json`.
- Start and stop: `laser up -d`, `laser down` (volumes stay).
- Per-project PHP and services live in `.laserstack`; change them with
  `laser use php 8.5`, `laser use redis`, `laser use redis off`,
  `laser use octane` / `laser use octane off`.
- Run code inside a project with `laser artisan`, `laser composer`, `laser php`,
  `laser node`, `laser npm`, `laser test`, from the project root.
- URLs are `https://<project>.<SUFFIX>/`; the dashboard is
  `https://laserstack.<SUFFIX>/`.
- Do not run destructive database commands (`migrate:fresh`, `db:wipe`,
  `migrate:reset`) unless the user explicitly asks. Do not stop the stack
  unless asked.
- MCP: `laser mcp` (stdio). `run` needs `LASER_MCP_ALLOW_RUN=1` and
  `confirm: true`; every other tool is read or explicit stack change.
