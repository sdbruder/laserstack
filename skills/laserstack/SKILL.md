---
name: laserstack
description: Use Laser Stack for local development of many projects: the laser CLI, per-project .laserstack markers, profiles, URLs, logs, and the laserstack MCP tools.
---

# Laser Stack

Laser Stack is the local Docker development stack on this machine. Installed
projects live under `PROJECTS_DIRECTORY` (from the stack `.env`, usually the
parent of the stack checkout) and answer at `https://<project>.<SUFFIX>/`
(`SUFFIX` is `localdev.it` by default).

The `laser` script in the stack checkout is the interface. Prefer the
`laserstack` MCP tools when the client has them; otherwise run `laser` in a
shell and read its machine-readable output.

## Project state (`<project>/.laserstack`)

The marker is `KEY=VALUE` lines, read by the stack and never sourced:

- `PHP_VERSION=8.4` — the PHP series of the project; empty follows the stack.
- `SERVICES=mysql,redis` — stack services the project needs. Known services:
  `mysql`, `mariadb`, `postgres`, `redis`, `valkey`, `memcached`,
  `elasticsearch`, `s3`, `gcs`, `azure`, `aws`.
- `OCTANE=frankenphp` — Laravel Octane on FrankenPHP (PHP 8.2 to 8.6 only).

Change the marker with `laser use`, not by hand:

```sh
laser use php 8.5
laser use redis
laser use redis off
laser use octane
laser use octane off
```

`laser use` writes `.laserstack` and, if the stack is up or a start is needed,
runs `laser up` and `laser scan`.

## Read state first

```sh
laser list --json        # servable projects: URL, driver, PHP, services, octane, port
laser status --json      # containers, active profiles, HTTPS, TLS, dashboard URL
laser diagnose --json    # issues with code, message and hint
```

`laser list` without arguments prints one human line per project. `laser ps
--format json` is the compose passthrough for live container state.

## Common commands

```sh
laser up -d              # start the stack (the MCP tool never opens a browser)
laser down               # remove containers and network; volumes stay
laser logs --tail 100 app
laser artisan test
laser composer install
laser php -v
laser npm run build
laser scan               # regenerate nginx vhosts and reload nginx
```

Per-project commands (`artisan`, `composer`, `php`, `node`, `npm`, `npx`,
`yarn`, `tinker`, `test`, `shell`, `appexec`) use the project of the current
directory; run them from the project root (or pass a path when using MCP).

## URLs and TLS

- Project: `https://<project>.<SUFFIX>/` (http when `HTTPS=off`).
- Dashboard: `https://laserstack.<SUFFIX>/`.
- The default suffix `localdev.it` needs no setup. A custom suffix needs
  `/etc/hosts` and a local CA (`laser tls`, `laser trust`).

## MCP tools (`laser mcp`, stdio)

Read: `list_projects`, `stack_status`, `project_info`, `project_logs`,
`versions`, `diagnose`, `get_url`.

Change: `stack_up`, `stack_down`, `stack_restart`, `set_project_php`,
`set_project_services`, `set_project_octane`, `scan`.

`run` (artisan, composer, php, node, npm, test) is disabled unless the MCP
server starts with `LASER_MCP_ALLOW_RUN=1` and the call passes `confirm: true`.
Destructive artisan commands such as `migrate:fresh`, `db:wipe` and
`migrate:reset` are always denied.

The MCP server never opens a browser. `get_url` returns addresses instead.
It is local and stdio-only: no account, no token, no network listener.

## Safety

- Do not run `laser down` unless the user wants the stack stopped.
- Do not run destructive database commands. If a test needs a fresh database,
  ask the user.
- Keep `.laserstack` changes scoped to the project the user named.
- Read `laser diagnose --json` before inventing a fix when `laser up` fails.
