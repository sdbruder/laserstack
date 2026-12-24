# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
## [Unreleased]

## [0.21.0] 2026-12-25

### Added

- Coding agents and a local MCP server. `laser mcp` runs a stdio MCP server
  (`bin/laser-mcp.py`, python3 standard library only) that exposes the stack as
  tools: read-only `list_projects`, `stack_status`, `project_info`,
  `project_logs`, `versions`, `diagnose` and `get_url`; changes `stack_up`,
  `stack_down`, `stack_restart`, `set_project_php`, `set_project_services`,
  `set_project_octane` and `scan`; and `run` (`artisan`, `composer`, `php`,
  `node`, `npm`, `test`), disabled unless the server starts with
  `LASER_MCP_ALLOW_RUN=1`, requiring `confirm: true` and denying destructive
  artisan commands. `stack_up` sets `LASER_UP_NO_DASHBOARD=1` so an agent start
  never opens a browser. `laser agents install [--agent claude|cursor|codex|copilot|agents]
  [--no-mcp] [--global]` writes the skill (`skills/laserstack/SKILL.md`), the
  `AGENTS.md` rules block (`agents/AGENTS.laserstack.md`) and merges the MCP
  entry into `.mcp.json` or the agent's config; `laser agent-rules` prints the
  block.
- Machine-readable CLI output and diagnostics: `laser list --json`,
  `laser status --json` (containers, active profiles, HTTPS/TLS, dashboard URL)
  and `laser diagnose --json` (stable issue codes with message and
  hint: `docker-unavailable`, `projects-directory-missing`,
  `unknown-php-series`, `unknown-project-php-series`, `unknown-service`,
  `tls-missing-certificate`, `container-unhealthy`, `container-exited`,
  `port-in-use`). `laser status` also has a human summary. Agent docs on the
  site: `agents.md`, `llms.txt`, the overview, features, documentation and
  roadmap pages, and the 0.21.0 release notes; README has a "Coding agents and
  MCP" section.
- Shell completion for bash and zsh: `completion/laser.bash` and
  `completion/_laser`, printed by `laser completion bash` and `laser completion
  zsh`. They complete the `laser` subcommands, the flags of `list`, `status`,
  `diagnose`, `update`, `tls`, `trust`, `scan`, `completion` and `mcp`,
  `agents install` (agents and options), `use` (PHP versions, services and
  `on`/`off`), and the docker compose commands and service names passed
  through by `laser`.

### Changed

- `laser up` opens the dashboard only when stdin and stdout are an interactive
  terminal. Piped or scripted runs, CI and the MCP server open no browser
  window; `LASER_UP_NO_DASHBOARD=1` still suppresses it explicitly.
- The site documents the MCP server, the agent installer, machine-readable
  state, diagnostics and shell completion on the overview, features,
  reference and roadmap pages. The release also announces them on X.

## [0.20.0] 2026-12-23

### Added

- Laravel Octane with FrankenPHP on PHP 8.2 to 8.6, in its own image and
  container per PHP series. A Laravel project whose `.laserstack` says
  `OCTANE=frankenphp` gets the `octane` driver: its own nginx vhost proxies
  `project.<SUFFIX>` to `octane<series>:<port>` and nginx of the `app` container
  keeps terminating TLS. `laserstack::profiles` adds the internal
  `octane82` … `octane86` profile of each series in use, so a stack pulls and
  runs only the image of the series of its Octane projects. The separate images
  `laserstack/octane:8.2` … `laserstack/octane:8.6` (8.2–8.5: 237–274 MB; 8.6:
  192 MB). Images 8.2 to 8.5 start from the official `dunglas/frankenphp`
  Alpine image of the series (PHP ZTS, rebuilt with PHP security patches); 8.6
  is the static FrankenPHP binary (the official 8.6 image drops PECL). All add
  bash, CA certificates and tzdata, and install the Laravel PHP extensions
  (pdo_mysql, pdo_pgsql, redis, memcached, intl, gd,
  zip, xsl, sodium, pcntl, mysqli, mbstring, sockets, opcache). The standard
  `laserstack/app` images stay free of FrankenPHP (the 8.6 app image goes back
  to 340 MB). FrankenPHP requires PHP 8.2+, so there is no octane image below
  8.2 and such a marker stays on php-fpm with a warning.
- `config/octane/start.sh` is the command of each `octane<series>` container:
  it reads its PHP series from `php`, keeps `php artisan octane:start
  --server=frankenphp` running for every marked project of that series, waits
  for composer's autoload and package manifest, starts a crashed server again
  after 5 s, restarts on `OCTANE_PORT` change, stops when the marker or the
  project goes, and logs `[octane:<project>]` lines (`laser logs octane<series>`).
  `laser up` starts the containers and waits until each server listens, so there
  is no server command to run; a stale host vhost after a manual `.laserstack`
  edit is detected and rescanned.
- `laser use octane` writes `OCTANE=frankenphp` and keeps the project on its
  PHP version (8.2 to 8.6; below 8.2 it tells you to raise it first);
  `laser use octane off` removes the marker and stops the container when no
  project of the series asks for it. `laser artisan`, `laser php` and
  `laser tinker` run in the `octane<series>` container of an active project
  (same PHP as the server; `octane:install --server=frankenphp` finds the
  binary without downloading one, and `octane:reload` reaches the server PID
  namespace). `laser test` and `laser artisan test`, `laser composer`,
  `laser shell` and `laser appexec` keep the standard app or `phpN` container
  with its tools. The port is `OCTANE_PORT` of the project `.env` or
  `.laserstack`, or 8000; two projects of the same series need two ports,
  different series live in different containers and can all use 8000.
- `laser list` shows the Octane backend and port of each project, the dashboard
  recognises the `octane` driver on PHP 8.2 to 8.6, `test/smoke.sh` covers the
  vhost per series, the https twin, the 8.5 routing, the 8.1 fallback and that
  the standard app image stays free of FrankenPHP, and the image repository has
  `octane/smoke.sh <image> <series>`, a nightly build matrix for the five
  images and `laserstack/octane:*` on Docker Hub. Documentation, README,
  `env.example` and the website cover all of it.

## [0.19.0] 2026-12-22

### Added

- The `valkey` profile, a Redis-compatible fork of Redis: image
  `valkey/valkey:${VALKEY_VERSION:-9.2}-alpine`, its config in
  `config/valkey/<version>/valkey.conf`, and `VALKEY_VERSION` in `.env`. It
  answers to `valkey:6379` inside the network, uses the `redis` PHP extension
  of the app images (`REDIS_HOST=valkey`, `REDIS_PORT=6379`,
  `REDIS_CLIENT=phpredis`), and publishes host port 6379 when it runs alone or
  6380 when the `redis` profile is active as well. `laser use valkey` writes it
  in a project's `.laserstack`, the dashboard probes it, and the smoke test
  covers it in the `cache` stage.
- A documentation section on cache alternatives: Valkey and Memcached are in
  the stack; Dragonfly, KeyDB and Garnet are not shipped, with the reason for
  each and the suggested alternative.

## [0.18.0] 2026-12-22

### Added

- Per-project service declarations in `.laserstack`. A project can state
  `SERVICES=redis,mysql` next to `PHP_VERSION=8.6`, and `laser up` activates
  the profile of every worker and service the projects ask for on top of the
  `PROFILES` of `.env`. A stack with `PHP_VERSION=8.5` and `PROFILES=mariadb`
  can therefore serve a project that needs PHP 8.6, redis and mysql.
  `laser use <service>` and `laser use <service> off` write the line, and
  `laser list` and the dashboard show the services of each project.
- MySQL and MariaDB can run at the same time. The default engine keeps the
  `db` alias and host port 3306; the other engine answers to its own name and
  publishes 3307. `laser mysql` follows the database engine a project declares
  in its `.laserstack`, or the default engine of the stack.
- `laser use` no longer edits `PROFILES` in `.env`: the per-project
  declarations are resolved at every `laser up`, and `laser use php off` keeps
  the `SERVICES` line of the project.

## [0.17.2] 2026-12-19

### Fixed

- The PHP 8.6 `php.ini` no longer sets `session.sid_length` or
  `session.sid_bits_per_character`. PHP 8.6 deprecates both and printed a
  startup deprecation warning for each.

## [0.17.1] 2026-12-10

### Added

- A two-stage Dockerfile example that builds an application with the
  development image and runs it on the production image of the same series:
  `laserstack/app` supplies composer, node and npm, `laserstack/app-prod`
  supplies nginx and php-fpm, and the same `PHP_VERSION` selects both. The
  example, its `.dockerignore` and the notes are in `examples/production`, on
  the examples page and in the documentation. A Laravel 12 application built
  this way measures 119 MB on PHP 8.4, against 89 MB for the empty production
  image and 318 MB for the development image.

### Fixed

- The production images pass the container environment to php-fpm
  (`clear_env = no`), so `docker run -e APP_KEY=…` and `-e DB_*` reach the
  application. The package default cleared the environment and a Laravel
  application answered 500; the smoke test now asserts that the value arrives.

## [0.17.0] 2026-12-10

### Added

- Production images: `laserstack/app-prod:<series>` for every series from 7.4
  to 8.6, published by the nightly workflow together with the development
  images. The production image carries the PHP surface of its series without
  the workstation toolchain: nginx, php-fpm and runit, the extensions of the
  series, uid 10001, a health check, `expose_php=Off`, a fixed document root
  and a dotfile deny. It measures 58–100 MB against 249–340 MB for the
  development image, because it builds from the Alpine release of the series
  instead of removing packages from the development image. Tags are the series,
  the exact PHP version and `latest` (8.5), for amd64 and arm64; `APP_DOMAIN`,
  `TRUST_FORWARDED_PROTO`, `TRUSTED_PROXY`, `PHP_MAX_CHILDREN` and
  `HEALTH_PATH` adapt it to one application behind a proxy.

### Changed

- The versions table follows the images of 8 December: PHP 8.3.37, 8.4.28 and
  8.5.13, nginx 1.30.8, and phpunit 12.5.47 on 8.3 and 13.5.1 on 8.4 and 8.5.
  The 8.6 image, on Alpine `edge` (3.25.0 at the time), moved to node 26.13.1
  with npm 12.2.3. PHP 8.2 remains 8.2.35: Alpine 3.22-stable has not
  backported 8.2.36.

## [0.16.0] 2026-12-02

### Added

- The app container scans the projects directory before nginx starts, and writes
  the vhost of every project that needs one into `/etc/nginx/sites-enabled`,
  and the multi-project vhost into `/etc/nginx/laserstack`, which nginx includes
  after the project vhosts because its regex matches every name under the suffix.
  `laser up -d` alone now serves Laravel Rust, WordPress, a project with a
  `laserstack-nginx.conf` and a project that asks for another PHP version;
  `laser scan` stays for the changes made while the stack is up. The scan of the
  container writes into the container filesystem, so `config/nginx/http.d` of
  the checkout stays clean.
- A `laravel-rust` driver: a project whose `Cargo.toml` depends on `laravel-rust`
  is identified, and its own vhost reverse-proxies `project.<SUFFIX>` to the HTTP
  server the project runs on the machine of the user, at
  `host.docker.internal:<port>`. The port is `SERVER_PORT` of the project `.env`,
  or `RUST_PORT` in `.laserstack`, or 8000. `laser list` shows the project and
  its port, and the dashboard identifies the driver.
- A `laravel-go` driver: a project whose `go.mod` requires `go.laravel.com` is
  identified, and its own vhost reverse-proxies `project.<SUFFIX>` to the HTTP
  server the project runs on the machine of the user, at
  `host.docker.internal:<port>`. The port is `SERVER_PORT` of the project `.env`,
  or `GO_PORT` in `.laserstack`, or 8000. `laser list` shows the project and its
  port, and the dashboard identifies the driver. The reverse-proxy vhost is one
  template, shared with the Laravel Rust driver.
- `laser up` opens the dashboard of the stack in the browser of the machine that
  runs it, once the containers are up. A service argument (`laser up db`) starts
  that part of the stack and opens nothing, and `laser use` suppresses the
  browser: its own `up` is a step of setting the version of a project.
- `laser open` opens the project of the current directory in the browser of the
  machine that runs the stack. The directory name is the name the stack serves
  the project by, so the command resolves the URL the same way `laser php` finds
  the container, and it takes the scheme from `HTTPS`. The opener follows the
  system: `wslview`, `powershell.exe` or `cmd.exe` on WSL, `open` on macOS and
  the BSDs, `xdg-open` on Linux; when none is available it prints the address.
- `tools/x` posts, replies and reads on X as @laserstackphp through
  `twitter-cli`, with the session cookie in the 1Password item "Laser Stack X"
  and `~/.laserstack-x` as the fallback. Before every command the wrapper proves
  the cookie belongs to that handle, because `twitter-cli` otherwise retries with
  the cookies of the browser. A post costs nothing.

### Changed

- PHP 8.6 is the release, PHP 8.6.0 (19 November 2026), and no longer a release
  candidate. The docs, the README table and the example output say 8.6.0. The
  image is still built from the Alpine testing repository and still does not
  take `latest`, which stays on 8.5.
- The 8.6 image has the `memcached` client: Alpine published
  `php86-pecl-memcached` 3.4.0 in the testing repository on 20 November, so the
  image installs it with the rest of the series. The cache stage of the smoke
  test no longer skips 8.6, and the README and the docs stop saying that the
  series carries the server without the client.
- The nightly build runs at 22:23 UTC, not 00:23 UTC. The features page said the
  old time.
- The site and the README follow @laserstackphp on X, the account `tools/x` posts
  from. @laserstack_sdb is unreachable: the password is lost and the recovery
  phone number is gone. The new handle keeps its password, two-factor seed,
  recovery codes and session cookie in the 1Password item "Laser Stack X", with
  `~/.laserstack-x` as the fallback for a machine without 1Password.

### Fixed

- `laser new` calls the browser opener of the system. It used the bare `open`
  of macOS and failed on Linux and WSL.
- `laser up` passes its arguments to compose: `laser up -d`, `laser up --build`
  and `laser up SERVICE` now reach `docker-compose up` instead of being dropped.
  The command started detached before this change too, so `-d` is only explicit.

## [0.15.0] 2026-11-19

### Added

- `laser versions` prints the versions of the tools baked into the app image —
  php, composer, phpunit, node, npm, yarn, nginx, git, supervisor — from
  `/etc/laserstack/versions.txt`, which the Dockerfiles of laserstack_app write
  at build time. The answer therefore comes from the image itself, and no file of
  this repository can go stale. An image built before that file existed has
  nothing to show: the command says so and exits 1, instead of failing with the
  error of the missing file. The smoke test asserts both answers.

- Four cloud emulator profiles, one per provider, each behind its own profile:
  `s3` (RustFS, the S3 API on 9000 and a console on 9001), `gcs`
  (fake-gcs-server, the Cloud Storage JSON API on 4443), `azure` (Azurite, blob,
  queue and table on 10000-10002) and `aws` (Floci, the AWS API on 4566, with
  queues, tables, functions and an S3 of its own). Each one answers the protocol
  of its provider under the name of its profile, so a project keeps the SDK of
  the provider and changes one endpoint, and none of the four needs an account,
  a token or a licence. `localstack/localstack` and `minio/minio`, the two
  defaults of the years before, archived their repositories in 2026 and
  LocalStack requires an account before its container starts at all.

- `test/cloud.php` is one round trip per emulator, with the standard library of
  PHP only: it signs its requests the way the SDK of the provider does (SigV4 for
  the S3 and queue calls, SharedKey for the Azure calls) and prints
  `ok <service>`. A project can run it to prove an endpoint of the stack without
  installing an SDK, and the smoke test runs it in a new `cloud` stage for every
  cloud profile, from inside the app container. `SMOKE_CLOUD_PROFILES` selects
  the profiles of that stage and an empty value skips it.

- The `s3` profile carries a one shot `s3-permissions` helper: the RustFS image
  runs as UID 10001 and does not take ownership of its volumes, so the helper
  chowns them before the server starts. A named volume is owned by root, and
  without the helper rustfs refuses a data directory it cannot write.

- The container of the mysql profile answers to `mysql` as well as to `db`, so a
  project can name the engine it needs (`DB_HOST=mysql`) next to
  `DB_HOST=mariadb` for the other profile, and keep `DB_HOST=db` to work with
  either. Before this, only `db` reached the mysql container: `mysql` was not a
  host name at all.

- A project can ask for another PHP version than the one of the stack, and
  several versions run at the same time. A `.laserstack` file in the project root
  (`PHP_VERSION=8.5`, written by `laser use php 8.5`) selects it, the profile
  `php85` starts one php-fpm-only container of that version, and `laser scan`
  renders the nginx vhost that sends the `.php` requests of that project to it.
  One container stays the front door — port 80/443, TLS, the dashboard and the
  vhosts do not move — and a project without the file behaves as before.
  `laser php`, `laser artisan`, `laser composer`, `laser test`, `laser tinker`,
  `laser shell` and `laser appexec` follow the marker of the project you are in,
  `laser list` prints the version of every project, and `laser use php off` takes
  the marker away again.

- The per-project vhost points at its upstream through a variable and the DNS of
  docker as resolver, so a worker that is not up fails that one project with a
  502 instead of keeping nginx from starting. `laser scan` warns when the profile
  of a marker is not in `PROFILES`, and it removes the vhost of a project that is
  gone.

- The smoke test has a `php` stage: it starts a second version next to the one
  under test and asserts which of the two answered each project, that the worker
  loads the php.ini of the repository and that `laser php` of the marker project
  runs the version of the marker.

- The front page of the dashboard shows the PHP version of every project that
  asks for one, next to its driver and its answer code.

### Fixed

- The https vhost of the stack is rendered by the container itself into
  `sites-enabled`, next to the http one, instead of by the scan into `http.d`.
  `nginx.conf` includes `http.d` first, so a per-project vhost is now the first
  match for its own names on 443 as well as on 80; before this, the https vhost
  of the stack shadowed it, and a project was served by the PHP of the app
  container over https while it answered over http from the version it asked for.
  The certificate under `config/tls` is what decides whether that vhost exists.

- `laser up` and `laser update` stop and remove the container of a profile that
  left `PROFILES`: dropping `redis` from the list, or the profile of a PHP version
  or a cloud emulator nobody asks for any more, really stops that container.
  Compose does not do that on its own: it counts a service behind a profile that
  is not active as part of the project, so `--remove-orphans` never touches it.
  `laser down` worked around it by removing every container of the project by
  hand, and now the two commands that start the stack do the same for the
  containers of the profiles that are not in `PROFILES`.

- The https vhost of the stack uses the `http2` parameter of `listen` instead of
  the `http2` directive. nginx 1.24 and older, which the images of 7.4, 8.0 and
  8.1 carry, do not know the directive, and one vhost that fails to load keeps
  nginx from starting at all. The bug was latent: the scan wrote that vhost into
  `config/nginx/http.d`, so a stack on 7.4, 8.0 or 8.1 that had been scanned
  before a restart ended up with a dead nginx.

- `laser up` restarts an app container that predates this release once, so a
  container that never read the new nginx command renders the https vhost again.
  `laser use php off` runs a scan, so the vhost of the marker goes away with the
  marker instead of serving the project from the worker until the next scan.

- `laser down` removes every container of the project, whatever profile it was
  started with. A container that a plain `docker-compose down` leaves behind
  keeps the network it was created in, and a later `laser up` of that profile
  then failed with `failed to set up container networking: network ... not
  found`, which took the whole `up` down with it — the app container included.

- The app images carry the `memcached` PHP extension from 7.4 to 8.5, so
  `PROFILES=memcached` is a cache store for a project and not only a server: the
  `Memcached` class sets a value and reads it back. PHP 8.6, a release candidate,
  still has neither an Alpine package nor a pecl build of the extension.

- The smoke test has a `cache` stage: for every PHP version it starts the redis
  and the memcached profile and asserts that the client of the image writes a
  value through the server and reads it back. `SMOKE_CACHE_PROFILES` selects the
  profiles, an empty value skips the stage, and `SMOKE_CACHE_SKIP_VERSIONS` names
  the series without a client (8.6 today).

- The site shows the dashboard instead of only describing it: a screenshot of its
  whole page next to the section, the https card listed in the text mockup, and a card
  in the overview grid that says what the page reports and links to it.

### Changed

- `MYSQL_VERSION` defaults to `8.4` instead of `8.0`. MySQL 8.0 reached end of
  life in April 2026 — 8.0.46 is its last release and it sits under Oracle's
  Sustaining Support — and Oracle's Critical Security Patch Update of November
  2026 says it plainly: releases outside Premier and Extended Support are not
  tested for the vulnerabilities it fixes, and earlier versions of affected
  releases are likely affected anyway. The `8.0` config directory and image stay
  available, the way the PHP `7.4` series does, for a project that needs that
  server. Only a new `.env` changes; a stack already on `8.0` keeps it. Changed in
  `env.example`, the three inline defaults of `docker-compose.yml`, the fallback
  of the smoke test, and the tables and snippets of the README, the documentation,
  the features page and the overview.

- A screenshot or a recording on the site tilts a little, carries an edge in the
  accent colour and a deep shadow, and straightens under the pointer. The pages
  here are dark and the images are dark, so the edge is what separates them.

- https is where you can see it: a line in the hero on the overview, the three
  things it buys in a band directly under it, and the https section moved from
  the ninth position of the features page to the first.

## [0.14.0] 2026-11-05

### Added

- The overview and the documentation say the images carry no `sshd` and no `ssh`
  client, so the OpenSSH-on-musl authentication bypass (CVE-2026-123158, fixed in
  10.6p2 on 2026-11-05) has no target in them, and that the nightly rebuild carries
  a fix without anyone doing anything.

- The dashboard says what https gives you and what it takes: a card with the mode,
  the certificate the container serves (subject, issuer, the names it covers, the
  validity window and the days left) and whether that copy is the published one or
  the CA of this machine. It reads the mounted certificate and never the key, runs
  no command and prints no credential; when the mode is off it names the two
  commands that turn it on.
- The overview grid and the comparison table carry the certificate story: a feature
  card on https from a certificate every browser already trusts (and what a secure
  context unlocks — service workers, `Secure` cookies, the clipboard — where
  `localhost` is not the name), and, in the project URL column, how each
  alternative gets to https: a per-site command and a CA of its own for Valet, Herd,
  Lando and lerd, https in the site setup for DDEV, nothing per site here.

- The Laser Stack dashboard, `public/index.php`. The checkout is one of the
  projects the stack serves, so the catch-all vhost answers for it on
  `laserstack.<SUFFIX>` as soon as `laser up -d` runs — no extra vhost, no extra
  container. It is a read-only page: the PHP series and the config directory of
  the container, the projects of `PROJECTS_DIRECTORY` with their links, the
  driver `laser scan` identifies each one by and their own vhosts, the answer of
  their front page, one socket test per service of the active profiles, the server
  version of the database, the version directories of `config/`, the extensions
  of the image and the head of this changelog. It writes nothing, runs no
  command and never prints a credential. The projects are tiles that fill the
  width and every link opens in its own tab; the pills of a tile are the driver
  `laser scan` found, the code the front page of the project answers with (one HEAD
  request through its vhost: green from 200 to 399, red from 400 up, grey when
  nothing answered within a second), `this page`, and the cases the driver does not
  describe — `no public/` on a project no driver claims, and `own vhost` on a
  project laserstack serves through a vhost of its own. The page reloads itself
  every thirty seconds while the tab is visible — keeping your place on the page —
  unless the URL asks for another interval or for none (`?refresh=10`,
  `?refresh=0`). `laser dashboard` opens the page in the browser of the machine
  that runs the stack, over https when `HTTPS=on`.
  The services card says which of MySQL and MariaDB the stack actually started —
  they share the `db` alias, so the one that answers to its own name is the one
  running — and it tells a service of an enabled profile that does not answer
  (`no answer`) from a service whose profile is off (`not running`).
- Optional HTTPS, in two modes. With the default suffix, `laser tls` downloads
  the published certificate of `*.localdev.it` from
  <https://localdev.it/laserstack/tls/> — a real certificate, already trusted by
  every browser on every platform, including the Windows browser of a WSL user —
  caches it, refreshes it within a month of its end of life, and falls back to the
  CA of the machine when the address is unreachable.
  `tools/issue-global-certificate.sh` issues and publishes that certificate and
  `docs/tls/` holds it; its private key is public by design, the way `local-ip.co`
  and `traefik.me` do it.
- With a suffix of your own, `laser tls` creates a certificate authority in
  `config/tls/ca` and issues a certificate that names every project of the
  projects directory, because a wildcard over a suffix of one label is refused by
  macOS and by other verifiers. `laser trust` puts that CA in the trust store of
  the platform — the system keychain on macOS, `update-ca-certificates` or
  `update-ca-trust` on Linux, and the Windows user store from WSL, which is the
  store the browser of a WSL user actually reads — and `laser trust --remove`
  takes it out again. One CA per machine covers every suffix.
- `HTTPS=on` adds `docker-compose.https.yml`: it publishes 443 and mounts
  `config/tls/serve` as a directory, so reissuing a certificate cannot leave the
  container holding a stale inode. The vhost belongs to the scan driver, which
  writes it when the mode is on and removes it when it is off, because nginx
  refuses to start when a vhost points at a certificate that is not mounted. Port
  80 and the http stack are untouched.
- `.github/workflows/publish-certificate.yml` renews the published certificate
  of `*.localdev.it` every Monday and republishes it, so no machine ever has to do
  it by hand. The provider that writes the challenge record comes from a repository
  variable, and each provider reads its own credential from a repository secret;
  while that credential is missing the run stops with a notice. A zone whose
  registrar offers no DNS API cannot be renewed from a workflow at all: the script
  then prints the challenge record to add and waits for an enter, and publishes the
  result the same way. The
  run caches `config/tls/lego`, the untracked store that holds the ACME account
  and the certificate, so a fresh runner renews only when 30 days are left
  instead of issuing a new certificate on every run. The run fails when the
  certificate ends up within two weeks of its expiry.

### Changed

- https is on by default. `laser up` provisions the certificate when a stack
  has never had one — the published one for the default suffix, the authority of
  this machine for a suffix of your own, where `laser trust` is still yours to
  run — and `HTTPS=off` in `.env` serves http on port 80 only. `env.example`
  ships `HTTPS=on`, and the smoke test asserts that a project answers over https
  with a certificate the container trusts, which is the default path now.

### Fixed

- The DNS-01 propagation check of `tools/issue-global-certificate.sh` asked the
  resolvers of the machine. On a GitHub runner that is the `systemd-resolved`
  stub, which serves an RRset for its whole TTL: the record of this challenge
  lives 120 seconds, so a retry read the answer of the attempt before it and the
  run failed on a record that no longer existed. The check now asks a public
  resolver, overridable with `LEGO_RESOLVERS`.

- `tools/issue-global-certificate.sh` handed lego `--email`, `--dns`,
  `--accept-tos`, `--path` and `--domains` as global flags. lego 5 keeps only
  the log and config flags global and takes the rest on the command, so a lego 5
  stopped with `flag provided but not defined: -email`. The script now decides by
  the major version: lego 5 gets the flags on `run --renew-days 30`, lego 4 keeps
  `renew --days 30`.
- The php-fpm pool of every PHP series cleared the environment, so no project
  could read `SUFFIX` or the `MYSQL_*` values the `app` service already sets in
  `docker-compose.yml`. The pools now carry `clear_env = no`, which is what makes
  those variables visible to PHP. They were already visible to any `docker exec`
  in the container, so this changes nothing about who can read them.

- `laser up` warned that `HTTPS=on` needed a certificate even when the
  certificate was in place: it looked at `config/tls/laserstack.pem`, a path
  `laser tls` never writes, instead of `config/tls/serve/laserstack.pem`, the
  file docker-compose.https.yml mounts. Found while serving the stack over
  https on the default suffix.
- The certificate workflow installed lego from `lego_$version_linux_amd64.tar.gz`:
  the shell read that as a single variable name, so the step stopped on the
  unset variable and lego was never installed. It reads `${version}` now.

## [0.13.2] 2026-11-05

### Added

- The comparison page, <https://localdev.it/laserstack/compare.html>: Valet, Herd,
  Sail, DDEV, Lando, Laradock and lerd on the axis that decides the bill — one
  stack for every project, or one container set per project. The facts come from
  each project's own documentation, dated, and the page gives as much room to when
  to choose something else as to where Laser Stack wins. It is in the navigation
  of every page, on the overview cards and in the README.
- A 16-second terminal demo of the real flow — `laser up -d`, `laser scan` over 17
  projects, a project answering 200, and the two containers that serve them all —
  at `docs/demo.gif`, on the overview page and in the README.

### Changed

- Each database engine keeps one data volume **per version**:
  `<project>_dbdata_<version>`, `<project>_mariadata_<version>` and
  `<project>_pgdata_<version>`. Switching `MYSQL_VERSION` — or the mariadb or
  postgres one — now starts that version with its own data directory and leaves
  the data of every other version untouched, so a version change no longer needs
  `laser down -v`. `test/smoke.sh` drops no volume either, where before a run with
  `SMOKE_MYSQL_VERSION` and the like destroyed the data of the other profiles.
  Migration: a stack that ran an older release keeps its data in the old,
  unversioned volume (`<project>_dbdata`). `docker volume create
  <project>_dbdata_<version>` plus a `cp -a` from the old volume to the new one
  moves it, otherwise that version starts from an empty database.

## [0.13.1] 2026-11-05

### Added

- `SUFFIX=localdev.it` needs no local DNS at all: every name under that domain —
  any depth, IPv4 and IPv6 — resolves to `127.0.0.1` and `::1`, so every project
  of the projects directory answers as `projecta.localdev.it` on the machine that
  runs the stack, with no `/etc/hosts` and no dnsmasq. The docs, the README, the
  `env.example` comment and the installer's next steps say so — including that a
  suffix change needs `laser up -d` before `laser scan` — and
  `https://localdev.it/` redirects to the site.
- `laser update` and `laser update --check`: fast-forward the checkout, pull the
  newest images of the active profiles, print the PHP version of the app image
  next to the one the container runs, and restart only the containers whose image
  changed. It pairs with the nightly rebuild of the app images in laserstack_app,
  whose series tag (`laserstack/app:8.4`) always carries the newest patch of that
  series, so a patch release reaches a running stack with one command.
- `docs/install`, the one-line installer served by the site:
  `curl -fsSL https://localdev.it/laserstack/install | bash`. It checks bash,
  git and docker with compose v2, clones the stack next to the projects (or
  fast-forwards a checkout that is already there), writes `env.example` to
  `.env` when there is none, and prints the steps left. It touches nothing else
  on the machine: no system package, no shell profile, no daemon.
- The project website, `docs/` in the repository, published by GitHub Pages at
  <https://localdev.it/laserstack/>: an overview with the measured cost of
  the stack, the features, the numbers with the method to reproduce them, a
  documentation and an examples page, and the roadmap. Static HTML and one CSS
  file, no build step and no framework.

### Changed

- `env.example` defaults `SUFFIX` to `localdev.it`, so a fresh install serves
  every project as `projecta.localdev.it` with no `/etc/hosts` line, no dnsmasq
  and nothing installed. `laser share` and the wordpress driver use the
  configured suffix instead of the hard-coded `.test` and `.local` they had, and
  `laser new` opens `http://<project>.<SUFFIX>/` and writes an `/etc/hosts` line
  only for a suffix of the user's own. The examples that need a hosts line use
  `test`, the name RFC 6761 reserves, instead of the legacy `local`.
- The project is also called *the localdev.it stack*: the README, the site hero,
  the installer help and the GitHub description say so, tied to the domain of the
  default suffix.

## [0.13.0] 2026-11-04

### Added

- One version variable per database engine, `MYSQL_VERSION`,
  `MARIADB_VERSION`, `POSTGRES_VERSION`, `REDIS_VERSION`, `MEMCACHED_VERSION`
  and `ELASTICSEARCH_VERSION`, the same capacity the PHP version has. The
  variable selects the image tag and the config directory
  `config/<engine>/<version>/`, which holds one directory per supported version.
  The defaults stay `mysql:8.0`, `mariadb:10.11`, `postgres:15.1-alpine`,
  `redis:8.10-alpine`, `memcached:1.6-alpine` and `elasticsearch:7.14.2`, so an
  existing `.env` behaves as before.
- The versions `MYSQL_VERSION=8.4`, `9.7` and `26.10`, `MARIADB_VERSION=11.4`,
  `11.8`, `12.3` and `13.0`, `POSTGRES_VERSION=16`, `17` and `18`,
  `REDIS_VERSION=8.8`, `8.6`, `8.4`, `8.2` and `7.4`, and
  `ELASTICSEARCH_VERSION=8.19.23` and `9.5.5`. `test/smoke.sh` takes
  `SMOKE_MYSQL_VERSION`, `SMOKE_MARIADB_VERSION` and `SMOKE_POSTGRES_VERSION`
  for a run with one of them, and drops the volumes first, because a data volume
  belongs to the server version that created it.

### Changed

- `laser mysql` runs the `mysql` client of the database container of the active
  profile over its unix socket, not the client of the app container. A client
  that ships with the server knows every authentication plugin of that server,
  and the socket is a secure transport for `caching_sha2_password`, the plugin
  that MySQL `8.4`, `9.7` and `26.10` use because MySQL 9.0 removed
  `mysql_native_password`. It also selects the name of the client per profile,
  `mariadb` for the mariadb one, whose images ship no `mysql` binary from 11.4
  on. That makes `laser mysql` work with every supported version; the client of
  the app image needs the `caching_sha2_password` plugin of
  `mariadb-connector-c`, which the images do not have, and the README states
  that limitation for a shell in the app container.
- The postgres service sets `PGDATA=/var/lib/postgresql/data`, the path of
  postgres 15 to 17 and of the entrypoint of the image. The images from
  postgres 18 changed their default to `/var/lib/postgresql/<major>/docker` and
  refuse to start when the data volume is at the older path.
- The config directory of the mysql profile is `config/mysql/8.0`,
  `config/postgres` is `config/postgres/15.1`, and every version directory
  carries its own copy of the config file. MariaDB, redis and elasticsearch have
  a config file of the repository now:
  `config/mariadb/<version>/laserstack.cnf`,
  `config/redis/<version>/redis.conf` and
  `config/elasticsearch/<version>/elasticsearch.yml`, the last one with
  `xpack.security.enabled: false`, which the images from elasticsearch 8 need.
- `config/mysql/<version>/docker.cnf` holds the authentication settings of the
  server version. On `8.0` the accounts use `mysql_native_password`
  (`default_authentication_plugin`). On `8.4` that option is gone and
  `mysql_native_password = ON` only *enables* the plugin, so its accounts use
  `caching_sha2_password`, the default of the server, like `9.7` and `26.10`,
  where the plugin does not exist at all. The host cache is off on every version
  through `host_cache_size = 0`, because MySQL removed `skip-host-cache` in 8.3
  and refuses to start with it.
- The documentation is split: `README.md` is the user documentation (installing,
  configuring and running the stack) and `CONTRIBUTING.md` is the development
  documentation (the repository layout, how the stack is put together, how to
  add a PHP or a database version, the smoke test, the release process and how
  to debug a container). The smoke test section moved out of the README
  unchanged, and the development documentation now shows how to run a sweep over
  every supported server version and where the manual probes of redis, memcached
  and elasticsearch are. The README also states that the app images carry no
  `memcached` PHP extension, so that profile serves the server only.

### Removed

- The `command:` line of the mysql and the mariadb service of
  `docker-compose.yml`. The option of the mysql one lives in the config
  directory of the version now, the option of the mariadb one was a
  compatibility no-op that the MariaDB image ignores.

## [0.12.0] 2026-11-04

### Added

- `config/php86` and `config/supervisord.8.6`, the config of the images of
  PHP 8.6. `PHP_VERSION=8.6` starts the new app image. PHP 8.6 has no stable
  release yet (GA is planned for 19 November 2026), so that image is a release
  candidate and does not take the `latest` tag, which stays on `8.5`.
- PHP 8.6 in the default version list of `test/smoke.sh`, and in the
  `PHP_VERSION` list of `env.example`.

### Changed

- The README lists the current versions of the app images: PHP 7.4.33, 8.0.30,
  8.1.34, 8.2.35, 8.3.36, 8.4.27, 8.5.12 and 8.6.0RC5, on Alpine 3.15, 3.16,
  3.19, 3.22, 3.24, 3.24, 3.24 and `edge`, plus node, npm, yarn, nginx,
  phpunit and xdebug of each series. Every image has composer 2.11.1. Before,
  the README listed composer 2.10.3 and stopped at PHP 8.5.
- The README `PROFILES` list names the image of each profile (`mysql:8.0`,
  `mariadb:10.11`, `postgres:15.1-alpine`, `redis:alpine`,
  `memcached:alpine`, `elasticsearch:7.14.2`).

## [0.11.1] 2026-10-24

### Added

- `test/smoke.sh` checks every database profile now, not only the profile of
  `.env`: `laser mysql` for mysql and mariadb, `laser psql` for postgres, and
  the PDO path of the app container to the server of the profile under the host
  name a project uses. `SMOKE_DB_PROFILES` limits the profiles. The test pulls
  the image of every version it starts, so an old image cannot fail it;
  `SMOKE_PULL=0` uses the local images.

### Changed

- The entry of 0.8.0 carries the date `2022-11-26` and the content of the tag
  `v0.8.0` (php 7.4 and 8.2, sqlite). Before, it carried the date `2024-05-11`
  and the bullets of 0.10.0 and 0.9.0, which have their own entries.

### Fixed

- The images of PHP 7.4 and 8.0 have `pdo_pgsql`. Without that driver a project
  could not reach the postgres profile from those two images, which the
  database stage of the smoke test showed. The image of 8.1 and newer had it.

## [0.11.0] 2026-10-24

### Added

- `config/php85` and `config/supervisord.8.5`, the config of the images of
  PHP 8.5.
- `test/smoke.sh`, a smoke test that starts the stack once per PHP version and
  checks php-fpm, the php.ini of the repository, an http request and the
  database command of the active profile.

### Changed

- `env.example` has the `MARIADB_*` variables of `docker-compose.yml` and the
  list of profiles has `mariadb`. Before, every docker compose command printed
  "variable is not set" for the four mariadb variables on a fresh clone.
- `.gitignore` ignores only `.env` and the vhosts that laserstack and
  `laser scan` write into `config/nginx/http.d`. Before, it ignored the whole
  `config` directory while many files of it were tracked, so a new config file
  needed `git add -f`.
- The README lists the versions of the app images, the `mariadb` profile and
  the configurable suffix. It no longer lists the missing postgres client of
  the app images, because the images have `psql` now.

### Removed

- The legacy configs `config/php`, `config/supervisord.php8`,
  `config/supervisord.php81` and `config/supervisord.latest`. `PHP_VERSION`
  takes the numeric values of the public images.

### Fixed

- The postgres profile keeps its data. Its volume is at
  `/var/lib/postgresql/data`, the data path of the postgres image, not at
  `/var/lib/mysql` of the mysql containers. Before, postgres ignored the
  volume and lost the database with the container.
- The postgres container reads `config/postgres/postgresql.conf`, mounted at
  `/etc/postgresql` and given to the server with
  `postgres -c config_file=…`. Before, laserstack mounted the directory at
  `/etc/mysql/conf.d`, a path only the mysql containers read.
- `laser psql` works. The app images install the postgres client now, which
  brings `psql` and `pg_dump`. Before, the command failed with "executable
  file not found in $PATH".
- The container of the mariadb profile answers to the name `db` too, the name
  of the service of the mysql profile. Projects that use `db` as the database
  host work with both profiles.
- `laser mysql` uses the database container of the active profile, `mariadb`
  for the mariadb profile and `db` for the mysql profile. Before, it always
  used `db` and thus failed with the mariadb profile.
- `laser mysql` and `laser psql` pass their arguments to the client. Before,
  they pasted the arguments into a `bash -c` string, so a query with a space
  or a semicolon failed. `laser psql` sets `PGPASSWORD` with `docker compose
  exec -e` now.
- The `mysql` client of the app container connects to `mariadb` again. That
  container has no TLS, and the client of the images of PHP 8.2 and newer
  requires TLS by default: "SSL is required, but the server does not support
  it". `config/my.cnf` turns TLS off for the client. Before, only an
  interactive shell had this setting, from the `~/.my.cnf` that
  `/root/.bashrc` writes.
- PHP 8.0 now mounts the config directory `/etc/php8` of its image. Before,
  laserstack mounted `/etc/php80`, a path the image does not use. Thus the
  php.ini and the php-fpm pool config of laserstack were inert and php-fpm
  ran as `nobody` instead of `laser`.
- Supervisord renders the multi-project vhost into `/etc/nginx/sites-enabled`
  inside the container, not into the mounted `config/nginx/http.d`. Before,
  every `laser up` wrote a generated vhost into the config directory of the
  host. That file also stayed active and added a second default server.
- `multilaravel::config` does not write a vhost anymore. It wrote a second
  default server into the config directory of the host as well.
- The app image has `/etc/nginx/http.d/nginx-site.conf` with
  `listen 80 default_server`. The compose mount replaces the whole vhost
  directory of the image. Thus the multi-project vhost of laserstack is the
  only default server.
- `config/supervisord.8.2` now renders the multi-project vhost from the
  template, like all other versions. Before, 8.2 did not serve wildcard
  `*.<SUFFIX>` hosts.
- A vhost for a single project must not use `default_server` next to the
  multi-project vhost. Both cannot be the default server.

## [0.10.0] 2024-05-11

### Added

- the dns suffix is configurable in `.env`
- one config directory per PHP version, and php runs as the user who owns the
  mounted directories instead of nobody
- php 8.3

### Fixed

- config fixes

## [0.9.0] 2022-12-10

### Added

- memcached, as a profile

### Changed

- the twitter account is in the README

## [0.8.0] 2022-11-26

### Added

- php 7.4 and 8.2, with their config
- sqlite support

## [0.7.0] 2022-11-12

### Added

- postgresql 15.1 added
- PROFILES now allow a list of additional containers you want running.

## [0.6.0] 2022-11-11

### Fixed

- 8.1 configs are fixed
- laser scan now identifies custom, wordpress and laravel & symfony (based on the multiProject config).
- laser mysql now uses the root user to allow database management (create, drop, etc)
- std nginx config fixed to not fail on a cold startup
- updated env.example

## [0.5.2] 2021-12-04

### Fixed

- broken nginx config fixed
- supervisor now needs a particular config for each php version

## [0.5.1] 2021-12-04

### Fixed

- README.md update

## [0.5.0] 2021-12-04

### Added

- php version is now also configurable in `.env`. Current possible values are `php8`, `php81` and `latest` which points to `php8` for now.

- `db`, `redis` and `elasticsearch` now are optional, the only container which is always executed is app (which runs nginx and php-fpm). To control which optional container are used change `OPTS` in `.env` file.

- additional php extensions added, namely, php8-curl, php8-ctype and php8-zip

- stats - top-like docker stats added to laser

- .my.cnf is now built from environment variables in .bashrc

- supervisord has editable config on config/supervisord/supervisord.conf,
  now mounted.

### Changed

- app container is now downloaded by default. You can still build yourself if
  you want, just uncomment the build part for app container on
  docker-compose.yml file.

- Updated dockerfile for app image

## [0.1.0] 2021-02-15

### Fixed

- Typo fix on CHANGELOG itself. duh.

- Typo in Dockerfile, `laser build` is now fixed.

- laser mysql now accepts parameters so you can call `laser mysql yourdatabase`

- fixed supervisor install, now supervisorctl works correctly.

### Changed

- DB_USER environment variable renamed to DB_USERNAME to be consistent with
  default Laravel environment. Breaking change, update your local .env file.

### Added

- multiple subdomains are now allowed per project supporting multi-tenant
  Laravel apps.

- sudo now is installed in app

- laser shell script now has subcommand appexec which allows you to call any
  binary in the container

- Added support for wordpress, particular laravel nginx configs and a generic
  overridable config per project. Check README.md for details.

## [0.0.2] 2021-01-31

### Added

- GNU libiconv preload to avoid Alpine Linux iconv issues

- Changelog added (following keep a changelog format)

### Fixed

- Laser stack now will WARN when called in a directory not hosted

## [0.0.1] 2021-01-29

### Added

- Initial release
