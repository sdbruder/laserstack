# Laser Stack

## Introduction

Laser Stack — the localdev.it stack — is a local Laravel development stack
powered by docker, like Laravel Sail, and multi-project like Valet. Aims to be
small and fast. It's opinionated: it does not support everything under the sun
but it's configurable, you can customize the container to suit your needs.

It supports macOS (Intel and Apple silicon), Linux, WSL2 and WSLg (Windows) and
it needs docker with compose v2.

Install it next to your projects with one line, or clone it yourself (see
[Getting started](#getting-started)):

```
curl -fsSL https://localdev.it/laserstack/install | bash
```

![Terminal recording: laser new helloworld creates the project, laser up starts two containers, curl https://helloworld.localdev.it/ answers HTTP/2 200, laser list, laser tls, laser php and laser dashboard describe the stack, and laser ps lists the two containers](docs/demo.gif)

Laser has a shell script around docker-compose as an interface to it, it exposes
all docker-compose commands and extends it with its own subcommands.

This file is the user documentation: installing the stack, configuring it and
running it. For the project itself, its test and its releases, read
[CONTRIBUTING.md](CONTRIBUTING.md).

The website is <https://localdev.it/laserstack/>: the same material in a
browsable form, with the measured numbers of the stack and copy-paste examples.
How it compares with Valet, Herd, Sail, DDEV, Lando and Laradock is on
<https://localdev.it/laserstack/compare.html>.

## Inspiration

Laser was inspired by [Laravel Sail](https://laravel.com/docs/8.x/sail) small footprint and [Valet](https://laravel.com/docs/8.x/valet)
multi-project capabilities.

## Goals / Design decisions

Be as small, simple and fast as possible:

- do not try to protect you from docker: if you try something that needs the stack up while it's down you will get the raw docker-compose error.
- simple and single shell script (`laser`) serve as an interface
- low number of containers: `app`, `db` and you can configure if you want `redis` and `elasticsearch`.
- small containers: Almost all containers are Alpine Linux based
- simple build process, only a single container is built
- nginx-based http serving, faster than php-based solutions
- prebuilt public images for related services (database, redis and ngrok)

## Limitations

- Currently we support Laravel, Symfony, WordPress, Laravel Rust, Laravel Go,
  Laravel Octane on FrankenPHP (PHP 8.2 to 8.6) and overridable per project nginx
  config. Those drivers are examples, and
  [CONTRIBUTING.md](CONTRIBUTING.md) describes how to add one.
- A suffix of your own needs `/etc/hosts`. The default `localdev.it` resolves
  every name under it to loopback for anyone, so it needs nothing (see
  [DNS resolution](#dns-resolution)).
- The app images carry the `redis` and `memcached` PHP extensions from 7.4 to
  8.6, so `PROFILES=memcached` is a cache store for a project and the `valkey`
  profile (Redis-compatible) uses the `Redis` class of phpredis.
- Four cloud emulators behind four profiles, each one answering the protocol of
  its provider, so a project keeps its SDK and changes one endpoint: `s3`
  (RustFS, the S3 API on 9000 and a console on 9001), `gcs` (fake-gcs-server,
  the Cloud Storage JSON API on 4443), `azure` (Azurite, blob, queue and table
  on 10000-10002) and `aws` (Floci, the AWS API on 4566, with queues, tables,
  functions and an S3 of its own). None of them needs an account, a token or a
  licence. The two defaults of the years before are gone: `localstack/localstack`
  and `minio/minio` archived their repositories in 2026, and LocalStack now
  requires an account before its container starts at all.
- The `mysql` client of a shell in the app container (`laser shell`,
  `laser appexec mysql`) is the client of the image and authenticates with
  `config/my.cnf`. It works with the mariadb profile and with mysql `8.0`. The
  app images do not carry the `caching_sha2_password` plugin of that client, so
  it cannot authenticate an account of mysql `8.4`, `9.7` or `26.10`; use
  `laser mysql` there, the client of the database container.

- The database servers are still one version per engine: a project selects its
  PHP, its database engine and its services, not the version of its database.
  `PROFILES=mysql` with `MYSQL_VERSION=9.7` is one mysql for every project, and
  two projects that need different database versions cannot run at the same
  time. That part of the roadmap item is not implemented, see
  [CONTRIBUTING.md](CONTRIBUTING.md).

## Versions

The app container is a public image per PHP series,
`laserstack/app:<major.minor>`. Each image runs the newest patch of its series
on the newest Alpine release that packages it:

| image  | PHP      | Alpine  | node      | npm     | yarn    | nginx  | phpunit | xdebug       |
| ------ | -------- | ------- | --------- | ------- | ------- | ------ | ------- | ------------ |
| `7.4`  | 7.4.33   | 3.15.11 | v16.20.2  | 8.1.3   | 1.22.17 | 1.20.2 | 9.6.39  | 3.1.4        |
| `8.0`  | 8.0.30   | 3.16.9  | v16.20.2  | 8.10.0  | 1.22.19 | 1.22.1 | 9.6.39  | 3.1.6        |
| `8.1`  | 8.1.34   | 3.19.9  | v20.15.1  | 10.2.5  | 1.22.19 | 1.24.0 | 10.5.67 | 3.3.2        |
| `8.2`  | 8.2.35   | 3.22.8  | v22.23.5  | 11.6.4  | 1.22.22 | 1.28.3 | 11.5.58 | 3.4.6        |
| `8.3`  | 8.3.37   | 3.24.4  | v24.22.3  | 11.12.1 | 1.22.22 | 1.30.8 | 12.5.47 | 3.5.3        |
| `8.4`  | 8.4.28   | 3.24.4  | v24.22.3  | 11.12.1 | 1.22.22 | 1.30.8 | 13.5.1  | 3.5.3        |
| `8.5`  | 8.5.13   | 3.24.4  | v24.22.3  | 11.12.1 | 1.22.22 | 1.30.8 | 13.5.1  | 3.5.3        |
| `8.6`  | 8.6.0    | edge (3.25.0) | v26.13.1  | 12.2.3  | 1.22.22 | 1.30.8 | 13.5.1  | 3.6.0alpha1  |

The table is a snapshot of the published images, read on 2026-12-08 with
`docker run --pull always` against all eight tags: php, node, npm, yarn, nginx
and phpunit come from `/etc/laserstack/versions.txt` of each image, Alpine from
`/etc/alpine-release`, xdebug from `php -r 'phpversion("xdebug");'`.
`laser versions` answers the same question for the image you actually have.

Every image carries composer, the mysql client and the postgres client
(`psql`, `pg_dump`), and `laser versions` prints the version of every tool the
image carries, read from the image itself (`/etc/laserstack/versions.txt`,
written at build time): the table above is a snapshot of one build, that command
answers for the image you actually have. The images from `7.4` to `8.6` also
carry the `memcached` extension, which makes the memcached profile a cache
store. `laser psql` uses the postgres client of the app container;
`laser mysql` runs in the database container, see the Versions table. Under
supervisord each image runs nginx (which serves the projects) and php-fpm. The
images are built from the Dockerfiles in
[laserstack_app](https://github.com/sdbruder/laserstack_app).

The tag `latest` is the newest released series, currently `8.5`. The `8.6`
series is released (PHP 8.6.0, 19 November 2026) and is built on Alpine `edge`,
with its PHP from the `edge/testing` repository. It does not take `latest`: the
nightly workflow pins that tag to 8.5 with `APP_LATEST`. `laser versions`
prints the versions the image carries. Every other image runs on the newest
Alpine release that packages its series.

The additional containers come from `docker-compose.yml`. Each engine has one
version variable that selects the image tag and the config directory
`config/<engine>/<version>`:

| engine        | variable                | default                | other versions                    | config directory                                   |
| ------------- | ----------------------- | ---------------------- | --------------------------------- | -------------------------------------------------- |
| MySQL         | `MYSQL_VERSION`         | `mysql:8.4`            | `8.0`, `9.7`, `26.10`             | `config/mysql/<version>/`                          |
| MariaDB       | `MARIADB_VERSION`       | `mariadb:10.11`        | `11.4`, `11.8`, `12.3`, `13.0`    | `config/mariadb/<version>/laserstack.cnf`          |
| PostgreSQL    | `POSTGRES_VERSION`      | `postgres:15.1-alpine` | `16`, `17`, `18`                  | `config/postgres/<version>/`                       |
| redis         | `REDIS_VERSION`         | `redis:8.10-alpine`    | `8.8`, `8.6`, `8.4`, `8.2`, `7.4` | `config/redis/<version>/redis.conf`                |
| valkey        | `VALKEY_VERSION`        | `valkey:9.2-alpine`    | none                              | `config/valkey/<version>/valkey.conf`              |
| memcached     | `MEMCACHED_VERSION`     | `memcached:1.6-alpine` | none                              | none, the image has no config file                 |
| Elasticsearch | `ELASTICSEARCH_VERSION` | `elasticsearch:7.14.2` | `8.19.23`, `9.5.5`                | `config/elasticsearch/<version>/elasticsearch.yml` |
| S3 (RustFS)   | `RUSTFS_VERSION`        | `rustfs/rustfs:1.0.4`  | none, an emulator follows the API | none, the settings are in `docker-compose.yml`      |
| Cloud Storage | `FAKE_GCS_VERSION`      | `fsouza/fake-gcs-server:1.56.1` | none                     | none, the flags are in `docker-compose.yml`         |
| Azure Storage | `AZURITE_VERSION`       | `mcr.microsoft.com/azure-storage/azurite:3.37.0` | none      | none, the flags are in `docker-compose.yml`         |
| AWS (Floci)   | `FLOCI_VERSION`         | `floci/floci:2.4.0`    | none                              | none, the environment is in `docker-compose.yml`    |

MySQL is the one engine whose default moved: `MYSQL_VERSION` starts at `8.4`
because 8.0 reached end of life in April 2026 — 8.0.46 is its last release, under
Oracle's Sustaining Support, so no new security fix reaches it. The `8.0`
directory and image stay listed and available, the same way the PHP `7.4` series
does, for a project that needs exactly that server.

The four cloud emulators are the exception to the rule of a version directory: an
emulator follows the API of its provider, not a numbered release of its own, so
its version variable pins the image the stack was tested with and nothing else.
A newer emulator is meant to answer everything the pinned one answered.

Each database engine keeps one data volume per version,
`<project>_dbdata_<version>`, `<project>_mariadata_<version>` and
`<project>_pgdata_<version>`, so switching a version starts it with its own data
directory and leaves the other versions' data untouched: a version change needs no
`laser down -v` and loses nothing. A data directory is still readable only by the
server version that created it, which is why the version is part of the name.
Stacks that ran an older release keep their data in the old, unversioned volume:
`docker volume create <project>_dbdata_<version>` and a `cp -a` between the two
volumes moves it.
The accounts of MySQL `8.4`, `9.7` and `26.10` use `caching_sha2_password`
(MySQL 9.0 removed `mysql_native_password`), which is why `laser mysql` runs the
client of the database container, not the client of the app container. The
postgres service pins `PGDATA=/var/lib/postgresql/data`: the images from
postgres 18 store their data in `/var/lib/postgresql/<major>/docker` by default
and refuse to start when a volume sits at the older path.

## Getting started

Clone Laser Stack in the same directory which you store your Laravel projects (`~/src` for example):

```
git clone https://github.com/sdbruder/laserstack.git
```

Copy env.example to .env:

```
cp env.example .env
```

Edit your .env to your liking. `env.example` uses PHP 8.4 and the `mysql` and
`redis` containers. Set `PHP_VERSION` to 7.4, 8.0, 8.1, 8.2, 8.3, 8.4, 8.5 or
8.6, and `PROFILES` to the containers you want to run.

The version of every database server is selectable with the variables
`MYSQL_VERSION`, `MARIADB_VERSION`, `POSTGRES_VERSION`, `REDIS_VERSION`,
`VALKEY_VERSION`, `MEMCACHED_VERSION` and `ELASTICSEARCH_VERSION`. They are
optional: without them `docker-compose.yml` uses the defaults of the Versions
table above.

Define also the usernames and passwords for mysql por postgresql and which
containers you want to run defining the `PROFILES` variable.

Setup an alias or add laserstack directory to your path:

```
# alias setup
alias laser=~/src/laserstack/laser
# or add ~/src/laserstack/laser to your $PATH in your ~/.bashrc or ~/.zshrc:
export PATH=$PATH:~/src/laserstack
```

Now you can start your dev stack:

```
laser up -d
```

It starts the containers and opens the dashboard of the stack,
`laserstack.<SUFFIX>`, in the browser of the machine that runs it when the
command runs in an interactive terminal. A pipe, a script, CI or the MCP
server gets no browser window. A service argument (`laser up db`) starts that
part of the stack only, without the dashboard.

And to get a shell in a particular project:

```
cd ../myproject
laser shell
```

To stop it:

```
laser stop
```

To look additional laser commands:

```
laser help
```

### Shell completion

Bash and zsh completion scripts ship with the stack. `laser completion bash`
and `laser completion zsh` print them, so an installed checkout needs no
extra file:

```sh
# bash, current shell
source <(laser completion bash)

# bash, persistent
laser completion bash > ~/.local/share/bash-completion/completions/laser
# on macOS with Homebrew bash-completion:
laser completion bash > "$(brew --prefix)/etc/bash_completion.d/laser"

# zsh
mkdir -p ~/.zsh/completion
laser completion zsh > ~/.zsh/completion/_laser
# in ~/.zshrc, once:
#   fpath=(~/.zsh/completion $fpath)
#   autoload -Uz compinit && compinit
```

Completion covers the `laser` subcommands, `--json`, `--check`, `--global`,
`--local`, `--remove`, `--fromscratch`, `--stack` (directories), `agents
install` (agents and options), `use` (PHP versions, services, `on`/`off`),
and the docker compose commands and service names the script passes through.

## Staying up to date

The app images are rebuilt every night in
[laserstack_app](https://github.com/sdbruder/laserstack_app): the tag of a PHP
series always carries the newest patch of that series, so a running stack can
take a patch release without changing anything else.

```
laser update --check    # fetch the code and the images, change nothing
laser update            # the same, then restart what changed
```

`laser update` fast-forwards the checkout (an edit of yours to a tracked file
stops that, on purpose), pulls the images of the active profiles, prints the PHP
version of the image next to the one the container runs, and restarts only the
containers whose image changed. A new PHP *series* is the one manual step: a
version directory in laserstack_app plus `config/php<VV>` and
`config/supervisord.<VV>` here, which
[CONTRIBUTING.md](CONTRIBUTING.md) describes.

## Production images

`laserstack/app-prod:<series>` is the PHP surface of the development image of
that series, built for one application on a server: nginx, php-fpm and runit,
the extensions of the series, and nothing else. It is built from the Alpine
release of the series, not from the development image, so the toolchain is not
present in a lower layer. The nightly workflow publishes it with the
development images, for amd64 and arm64, as `<series>`, `<php version>` and
`latest` (8.5).

Sizes from `docker images` on arm64, measured on 2026-12-10:

| PHP series | `laserstack/app` | `laserstack/app-prod` | production is |
| ---------- | ---------------- | --------------------- | ------------- |
| `7.4`      | 277 MB           | 82.9 MB               | 3.3× smaller  |
| `8.0`      | 249 MB           | 57.9 MB               | 4.3× smaller  |
| `8.1`      | 331 MB           | 80.8 MB               | 4.1× smaller  |
| `8.2`      | 308 MB           | 80.8 MB               | 3.8× smaller  |
| `8.3`      | 314 MB           | 86.7 MB               | 3.6× smaller  |
| `8.4`      | 318 MB           | 89.0 MB               | 3.6× smaller  |
| `8.5`      | 328 MB           | 99.0 MB               | 3.3× smaller  |
| `8.6`      | 340 MB           | 99.9 MB               | 3.4× smaller  |

Laravel Octane lives in its own images, `laserstack/octane:8.2` …
`laserstack/octane:8.6` (8.2–8.5: 237–274 MB; 8.6: 192 MB), one per PHP series:
PHP 8.2 to 8.5 start from the official `dunglas/frankenphp` Alpine image of the
series (PHP ZTS, rebuilt with PHP security patches); PHP 8.6 uses the static
FrankenPHP binary (the official 8.6 image drops PECL). All add bash, CA
certificates, tzdata and the Laravel PHP
extensions (pdo_mysql, pdo_pgsql, redis, memcached, intl, gd, zip, xsl, sodium,
pcntl, mysqli, mbstring, sockets, opcache). No standard app image carries
`frankenphp`. The `octane<series>` profile (`octane85` for PHP 8.5) is added by
the stack only when a project of that series asks for `OCTANE=frankenphp`, so a
series image is pulled and run only then. FrankenPHP requires PHP 8.2+, so there
is no octane image below 8.2.

The production image does not have:

- **the workstation toolchain**: no `composer`, `phpunit`, `node`, `npm`,
  `yarn`, `git`, `vim` or `sudo`, and no `mysql` or `psql` client;
- **xdebug**, so no profiler trigger can slow the application down;
- **root**: every process runs as `app`, uid 10001;
- **supervisord**: runit is PID 1 and restarts nginx and php-fpm when they exit;
- **the multi-project vhost**: one fixed document root, with `server_name _`
  (any Host) or the `APP_DOMAIN` given at build time;
- **TLS**: it listens on 8080, so terminate TLS at a proxy or mount the
  configuration of `examples/nginx`;
- **application code or vendor**: the image carries neither, and it has no
  composer to build them.

It keeps the extensions of the series (mbstring, intl, gd, pdo_mysql,
pdo_pgsql, mysqli, zip, xsl, sodium, pcntl, json, redis and memcached), opcache
without timestamp checks, the 100 MiB upload limit, the 30-day static cache,
the dotfile deny and a health check. Run it with an app mounted read-only:

```sh
docker run --init -p 8080:8080 \
  -v /srv/app:/var/www/app:ro \
  -v app-storage:/var/www/app/storage \
  laserstack/app-prod:8.5
```

The build adapts it to one application:

```sh
APP_DOMAIN=app.example.com ./prod/build.sh 8.5          # one server_name
TRUST_FORWARDED_PROTO=1 TRUSTED_PROXY=10.0.0.0/8 \
  ./prod/build.sh 8.5                                   # behind a TLS balancer
PHP_MAX_CHILDREN=32 HEALTH_PATH=/up ./prod/build.sh 8.5 # pool and probe
```

[PRODUCTION.md](https://github.com/sdbruder/laserstack_app/blob/master/PRODUCTION.md)
in laserstack_app has the checks, the nginx examples and the reasoning.

### Build an application image

Use the development image to build and the production image of the same series
to run:

```dockerfile
# One value selects both images, so the runtime is the series that built.
ARG PHP_VERSION=8.4

# Build stage: composer, node and npm live here, and none of it ships.
FROM laserstack/app:${PHP_VERSION} AS build
WORKDIR /app

# The build context: this directory. .dockerignore keeps .env, vendor,
# node_modules and the caches out of it.
COPY . .

# Install production PHP packages, build the assets, then drop node_modules
# before the runtime copy (the build needs node, the runtime does not).
RUN composer install --no-dev --optimize --no-progress \
 && npm ci && npm run build && rm -rf node_modules

# Runtime stage: nginx, php-fpm, runit, uid 10001.
FROM laserstack/app-prod:${PHP_VERSION}

# The finished application, owned by the runtime user so storage/ and
# bootstrap/cache/ stay writable by php-fpm.
COPY --from=build --chown=app:app /app /var/www/app
```

```sh
docker build --build-arg PHP_VERSION=8.4 -t myapp:latest .
docker run --init -p 8080:8080 --env-file .env.production myapp:latest
```

The complete Dockerfile and `.dockerignore` are in
[examples/production](examples/production). Keep `.env`, `vendor`,
`node_modules`, `public/build` and `bootstrap/cache/*.php` in the
`.dockerignore`: a cache built with development packages breaks
`package:discover` after `--no-dev`. `rm -rf node_modules` keeps the copy into
the runtime stage small, `--chown=app:app` keeps `storage/` and
`bootstrap/cache/` writable by uid 10001, and `--env-file` supplies
`APP_KEY`, `DB_*` and the rest without baking them into the image. A Laravel 12
application built this way measured 119 MB on PHP 8.4.

## PROFILES setup

`PROFILES` define a comma separated list of additional containers you want to
run. The available profiles, each with the image `docker-compose.yml` pulls:

- mysql (`mysql:${MYSQL_VERSION}`, default `mysql:8.4`)
- mariadb (`mariadb:${MARIADB_VERSION}`, default `mariadb:10.11`)
- postgres (`postgres:${POSTGRES_VERSION}-alpine`, default `postgres:15.1-alpine`)
- redis (`redis:${REDIS_VERSION}-alpine`, default `redis:8.10-alpine`)
- valkey (`valkey:${VALKEY_VERSION}-alpine`, default `valkey:9.2-alpine`, the
  Redis-compatible fork; host port 6379, or 6380 when the redis profile is
  active as well, and always `valkey:6379` inside the network)
- memcached (`memcached:${MEMCACHED_VERSION}-alpine`, default `memcached:1.6-alpine`)
- elasticsearch (`elasticsearch:${ELASTICSEARCH_VERSION}`, default `elasticsearch:7.14.2`)
- s3 (`rustfs/rustfs:${RUSTFS_VERSION}`, default `rustfs/rustfs:1.0.4`, the S3
  API on 9000 and its console on 9001)
- gcs (`fsouza/fake-gcs-server:${FAKE_GCS_VERSION}`, default `:1.56.1`, the
  Cloud Storage JSON API on 4443)
- azure (`mcr.microsoft.com/azure-storage/azurite:${AZURITE_VERSION}`, default
  `:3.37.0`, blob, queue and table on 10000, 10001 and 10002)
- aws (`floci/floci:${FLOCI_VERSION}`, default `:2.4.0`, the AWS API on 4566)
- php74, php80, php81, php82, php83, php84, php85, php86
  (`laserstack/app:<version>`, the same image as the app container with only
  php-fpm running, one profile per PHP version a project asks for, see
  [Several PHP versions at the same time](#several-php-versions-at-the-same-time))
- octane82, octane83, octane84, octane85, octane86 (`laserstack/octane:<series>`,
  not normally written in `PROFILES`: the stack adds the series of a project
  that asks for `OCTANE=frankenphp`; no nginx, no php-fpm and no published port,
  only the Octane servers of the projects of that series)

The container of the mysql profile answers to `mysql` and to `db`, the container
of the mariadb profile to `mariadb` and to `db` as well. A project can name the
engine it needs (`DB_HOST=mysql`, `DB_HOST=mariadb`) or use `db` and work with
both profiles without a change. MySQL and MariaDB can run at the same time: the
default engine (the first of the two in `PROFILES` of `.env`, otherwise the
first one a project asks for) keeps port 3306 and the `db` alias, and the other
publishes 3307 and answers to its own name only.

### The cloud emulators

Each cloud profile answers the protocol of its provider on the network of the
stack, under the name of the profile, so a project keeps the SDK of the provider
and changes its endpoint:

| profile | a project reaches it as           | a project sets                                                                                                                 |
| ------- | --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| s3      | `s3:9000`, console `s3:9001`      | `AWS_ENDPOINT_URL=http://s3:9000` and `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` from `S3_ACCESS_KEY`/`S3_SECRET_KEY`           |
| gcs     | `gcs:4443`                        | `STORAGE_EMULATOR_HOST=http://gcs:4443`                                                                                        |
| azure   | `azure:10000`, `:10001`, `:10002` | `AZURE_STORAGE_CONNECTION_STRING` with the development account of Azurite: `devstoreaccount1`, its published key, and `BlobEndpoint=http://azure:10000/devstoreaccount1` |
| aws     | `aws:4566`                        | `AWS_ENDPOINT_URL=http://aws:4566`, any credentials, `AWS_REGION`                                                              |

No PHP extension takes part: the clients are packages of the project
(`aws/aws-sdk-php`, `google/cloud-storage`, `microsoft/azure-storage-blob`).
`php test/cloud.php s3` inside a project proves an endpoint of the stack without
an SDK, and `php test/cloud.php aws` does the same for the queues. The `aws`
profile serves an S3 API of its own as well, so one endpoint can carry the
buckets and the queues of a project; the `s3` profile is the dedicated server
with the console.

The data of an emulator survives `laser down` in its own volume
(`<project>_s3data`, `_gcsdata`, `_azuredata`, `_awsdata`), and
`FLOCI_STORAGE_MODE=memory` starts the AWS one empty at every `up`. The console
of RustFS is on `http://s3:9001` (`rustfsadmin`/`rustfsadmin` until you set
`S3_ACCESS_KEY`/`S3_SECRET_KEY`), and the console of Floci is on
`http://aws:4566/_floci/ui`: its first request starts a sidecar container, which
is why that service mounts the docker socket, and
`FLOCI_SERVICES_UI_ENABLED=false` keeps it off.

The postgres container keeps its data in the `pgdata` volume and reads the
config directory of its version, `config/postgres/<version>/`. The container of
the mysql profile reads `config/mysql/<version>/`, the container of the mariadb
profile reads `config/mariadb/<version>/laserstack.cnf`, redis reads
`config/redis/<version>/redis.conf`, valkey reads
`config/valkey/<version>/valkey.conf` and elasticsearch
`config/elasticsearch/<version>/elasticsearch.yml`. memcached has no config
file, its image takes the settings as command flags. The app images carry the
`memcached` and `redis` extensions, so the redis, valkey and memcached profiles
are cache stores for the projects, not only a server next to them.

### Cache alternatives

`PROFILES=redis` and `PROFILES=valkey` are the two Redis-compatible profiles.
Valkey is a maintained, BSD-3 fork of Redis: a project points its Laravel
settings at it with `REDIS_HOST=valkey`, `REDIS_PORT=6379`,
`REDIS_CLIENT=phpredis`, and the app images already carry that PHP extension.
Redis keeps host port 6379; when both profiles run, valkey publishes 6380.
`PROFILES=memcached` is the cache-only option: `CACHE_STORE=memcached` and
`SESSION_DRIVER=memcached` work, but it has no queue, locks, pub/sub, tags,
persistence or Lua scripts.

Three other Redis-compatible servers are not shipped:

- **Dragonfly** is fast and memory efficient, but its license is
  source-available from v2.1 (not OSI), and the free production tier of
  Dragonfly Enterprise is capped at 100 vCPUs. Use `valkey` or `redis` for
  local development, or point a project at a Dragonfly server with
  `REDIS_HOST`/`REDIS_PORT` when it needs one;
- **KeyDB** is a multithreaded Redis fork without active maintenance: its
  maintainer left Snapchat in January 2025. Use `valkey`;
- **Garnet** (Microsoft) speaks RESP, but its command compatibility is still
  partial: verify Lua (`EVAL`), pub/sub and blocking commands before using it
  with Laravel queues and locks. Use `valkey` or `redis`.

A project that needs a server outside the stack, such as a managed Redis or
Valkey, sets `REDIS_HOST` and `REDIS_PORT` in its `.env`; no stack change is
needed because the `redis` PHP extension is already in the image.

### Several PHP versions and services at the same time

Every project of the stack is served by the `app` container, which runs the
`PHP_VERSION` of `.env`. A project that needs another PHP version, or services
of the stack that the rest of the stack does not need, states them in a
`.laserstack` file in its root:

```
PHP_VERSION=8.6
SERVICES=redis,mysql
```

With `.env` at `PHP_VERSION=8.5` and `PROFILES=mariadb`, `laser up -d` then
starts the app container, the `php86` worker, redis, mysql and mariadb. The
`php85` worker, redis and mysql need not be in the `PROFILES` of `.env`: the
profiles that `laser up` activates are the `PROFILES` of `.env` plus the
`PHP_VERSION` and `SERVICES` of every project in the projects directory.

`laser use php 8.6`, `laser use redis` and `laser use redis off`, run inside the
project, write those lines in `.laserstack` and run `laser up -d` plus
`laser scan`. `laser use php off` removes `PHP_VERSION` from the file and keeps
`SERVICES`; the project follows `PHP_VERSION` again. `laser use octane` adds
`OCTANE=frankenphp` on the PHP version of the project, 8.2 to 8.6 (see
[Laravel Octane with FrankenPHP](#laravel-octane-with-frankenphp-php-82-to-86)).
A project can name the
database engine it needs in `SERVICES` (`mysql` or `mariadb`) and set
`DB_HOST=mysql` or `DB_HOST=mariadb` in its `.env`; the `db` alias keeps naming
the default engine of the stack.

A worker profile starts one container for that version: the same image with
php-fpm running, no nginx, no published port. `laser scan` renders one
nginx vhost per project that asks for a version, and the nginx of the app
container sends the `.php` requests of that project to the worker. Everything
else stays where it is: one container publishes port 80 and 443, terminates TLS,
serves the dashboard and holds the vhosts, so the entry in `/etc/hosts`, the
certificate and `laser share` do not change. A project without a `.laserstack`
behaves exactly as before.

`laser php`, `laser artisan`, `laser composer`, `laser test`, `laser tinker`,
`laser shell` and `laser appexec` run in the container of the project you are
in; `laser list` prints the PHP version, the services and the Rust, Go or Octane
backend of every project. `laser open` opens the project of the current
directory in the browser of the machine that runs the stack. `node`, `npm` and
`yarn` always run in the app container: one node for the whole stack. `laser
mysql` follows the database engine a project declares in `SERVICES`, or the
default engine of the stack.

Two things to know: extensions, opcache and xdebug are a property of the version
and not of the project, and an idle worker costs tens of megabytes. Running
`laser up` after a change of `.laserstack` is what starts a worker or a service
that a project newly asks for, and stops one that no project asks for any more.

### PROFILES Examples

- app and mysql: `PROFILES=mysql`
- app and mariadb: `PROFILES=mariadb`
- app and postgres: `PROFILES=postgres`
- postgres and redis: `PROFILES=postgres,redis`
- mysql and valkey: `PROFILES=mysql,valkey`
- mysql, redis and elastic: `PROFILES=mysql,redis,elasticsearch`
- mysql and memcached: `PROFILES=mysql,memcached`
- mysql and PHP 8.5: `PROFILES=mysql,php85`
- mariadb, redis and PHP 8.2: `PROFILES=mariadb,redis,php82`
- mysql and the S3 API: `PROFILES=mysql,s3`
- every cloud emulator and redis: `PROFILES=redis,s3,gcs,azure,aws`
- postgres, the S3 API and two PHP versions: `PROFILES=postgres,s3,php82,php85`

## Other frameworks support

Laser Stack serves Laravel, Symfony, WordPress, Laravel Rust, Laravel Go,
Laravel Octane on FrankenPHP (PHP 8.2 to 8.6) and any other PHP project.

A Laravel or Symfony project with a `public/index.php` needs no vhost of its
own: the multi-project vhost, which the stack renders at every nginx start,
answers for every name under the suffix, so a directory you add is served on its
own name at once. **A project that needs a vhost of its own** is one of five
things: it ships a `laserstack-nginx.conf`, it is WordPress (its front page is
the project root, and a vhost rooted at `public/` cannot serve it), it is
Laravel Rust or Laravel Go (those frameworks run their own HTTP server), it is
Laravel Octane on FrankenPHP (its Octane server runs in its `octane<series>`
container), or it asks for another PHP version in `.laserstack`.

The stack scans the projects directory at every nginx start, before nginx reads
its vhosts: `laser up -d` alone serves all of them. `laser scan` runs the same
walk while the stack is up, for the changes you make without a restart.

The scan asks every driver in `libs/` about a directory, and the first one that
recognises it writes the vhost of that project.

| driver | the project carries | how it is served |
|---|---|---|
| `laravel` | an `artisan` file and `public/index.php` | the multi-project vhost |
| `symfony` | a `symfony.lock` and `public/index.php` | the multi-project vhost |
| `wordpress` | a `wp-config.php` (or `-sample.php`) | its own vhost, rooted at the project |
| `laravel-rust` | a `Cargo.toml` that depends on `laravel-rust` | its own vhost, a reverse proxy to the server the project runs |
| `laravel-go` | a `go.mod` that requires `go.laravel.com` | its own vhost, a reverse proxy to the server the project runs |
| `octane` | a Laravel project with `OCTANE=frankenphp` in `.laserstack`, on PHP 8.2 to 8.6 | its own vhost, a reverse proxy to the Octane server in its `octane<series>` container |
| `generic` | a `laserstack-nginx.conf` | its own vhost: that file, copied |

### Laravel Rust and Laravel Go

Laravel for Rust and Laravel for Go compile to a binary that runs its own HTTP
server. The stack does not start that server and does not serve the project
through php-fpm: run `laravel serve` (Rust) or `laravel dev` (Go), or the
application binary, in the project, and the vhost of the driver proxies
`project.<SUFFIX>` to `host.docker.internal:<port>`, nginx of the app container
being the front door.

The port is `SERVER_PORT` of the project `.env` (the framework reads it itself),
or `RUST_PORT` in `.laserstack` for a Rust project, or `GO_PORT` for a Go one, or
8000, the framework default. Two projects at the same time need two ports, so
give each one its own and start its server with the same value:

```
# in the project
echo 'SERVER_PORT=8001' >> .env
laravel dev                  # Laravel Go
laravel serve --port 8001    # Laravel Rust
```

On macOS and Windows Docker reaches the server on the loopback of the host, so
the framework default of `127.0.0.1` works as it is. On Linux it does not: start
the server with `SERVER_HOST=0.0.0.0`, or the vhost answers 502.

The vhost forwards `Host` and the `X-Forwarded-*` headers. Over `HTTPS=on`, the
application has to trust the proxy to build `https` URLs: set the proxies of the
framework to the network of the stack, `172.16.0.0/12`, as its deployment guide
describes (`middleware.trust_proxies` in `src/app.rs` for Rust, `m.Proxies` in
`bootstrap/app.go` for Go).

You can still ship a `laserstack-nginx.conf` in the project: it wins, as it does
for every other driver.

### Laravel Octane with FrankenPHP (PHP 8.2 to 8.6)

A Laravel project can run on [Laravel Octane](https://laravel.com/docs/octane)
with FrankenPHP in worker mode, so the framework boots once per worker. The
stack supports this on **PHP 8.2 to 8.6**, in the separate
`laserstack/octane:8.2` … `laserstack/octane:8.6` images (8.2–8.5: 237–274 MB; 8.6: 192 MB): one per
PHP series. PHP 8.2 to 8.5 start from the official `dunglas/frankenphp` Alpine
image of that series (PHP ZTS, updated with PHP security patches); PHP 8.6 uses
the static FrankenPHP binary (the official 8.6 image drops PECL). All add bash,
CA certificates, tzdata and the Laravel PHP extensions. The standard `laserstack/app` images stay
free of FrankenPHP. FrankenPHP requires PHP 8.2+, so there is no octane image
below 8.2, and a marker on such a series stays on php-fpm with a warning.

Enable the option and install Octane:

```
laser use octane
laser composer require laravel/octane
laser artisan octane:install --server=frankenphp
```

`laser use octane` writes `OCTANE=frankenphp` in `.laserstack` and keeps the
project on its PHP version (8.2 to 8.6; on another series it asks you to raise
it first). The stack adds the `octane<series>` profile (`octane85` for PHP 8.5),
so `laser up` starts that container. `laser composer` stays in the standard app
or `phpN` container of the project; `laser artisan`, `laser php` and `laser
tinker` for an Octane project run in its `octane<series>` container, whose PHP
is the runtime of the server and whose PID namespace lets `octane:reload` reach
the server. So `octane:install --server=frankenphp` finds the binary and does
not download a second one into the project. `laser test` (and `laser artisan
test`), `laser shell` and `laser appexec` keep the standard container with its
tools; the tests run there with the same vendor PHPUnit and Xdebug as any other
project.

There is no server command to run. `config/octane/start.sh` is the command of
each `octane<series>` container: it serves only projects of its PHP series,
keeps `php artisan octane:start --server=frankenphp` running for every project
whose `.laserstack` says `OCTANE=frankenphp`, starts it as soon as
`laravel/octane` is installed, restarts it after a crash or a port change, and
stops it when the marker goes. Its log is `laser logs octane<series>`, with the
project name in front of every line. The scan gives the project its own vhost, a
reverse proxy to `octane<series>:<port>`.

`laser up` starts everything and waits until each Octane server listens before
it returns, so one `laser up` is enough after a restart or a marker change. A
manual `.laserstack` edit that leaves an old host vhost is detected and the
scan runs again. `laser use octane off` removes the marker; the profile goes at
the next up, the container stops when no project of that series asks for it,
and the project returns to php-fpm. If the package is not installed yet, the
marker is already written and the server starts by itself when
`laravel/octane` finishes installing.

The server listens on `OCTANE_PORT` of the project `.env` or `.laserstack`, or
8000. Two Octane projects of the same PHP series at the same time need two ports
(Octane moves its admin port with the server port, so 8000 and 8001 get 2019
and 2020); projects of different series live in different containers and can
all use 8000. As with
Laravel Rust and Laravel Go, the front door is still nginx: it terminates TLS
and proxies `project.<SUFFIX>` to the Octane server. Over `HTTPS=on`, make
Laravel trust the nginx proxy (the stack network, `172.16.0.0/12`, for example
with `$middleware->trustProxies(at: ['172.16.0.0/12']);`) or every URL the
application builds is `http://`.

Octane keeps application state in memory between requests: a package that
keeps state in globals or statics can leak between requests. Use
`laser artisan octane:reload` after a deploy while the server runs; a `.env`
change that needs a new process takes `laser down` and `laser up`. Sessions,
cache and locks still belong in Redis, Valkey or the database.

A project of no driver is served by the multi-project vhost when it has a
`public/index.php`. Two ways to give one project a vhost of its own:

- **through the driver**: put a `laserstack-nginx.conf` in the project root.
  `laser scan` copies it to `config/nginx/http.d/<project>.conf`, and the project
  is identified as `generic`;
- **by hand**: write `config/nginx/http.d/<project>.conf` yourself, for a project
  no driver claims. `laser scan` writes nothing for such a project, so the file
  is yours and survives every scan.

Either way the project is served from `/var/www/<project>`, answers on its own
name and on `*.<project>.<SUFFIX>`, and the dashboard marks it `own vhost`. The
scan at every nginx start picks up a project you add, change or remove; `laser
scan` does the same while the stack is up, and restarts nginx only when the
vhosts really changed. A scan of a directory without one of these projects is a
no-op. A removed project takes the vhost that `.laserstack`
produced with it; the copy of a `laserstack-nginx.conf` stays where it is, which
is harmless — the name answers 404 from nginx — and deleting that file by hand is
the cleanup.

With `HTTPS=on`, the multi-project vhost serves the projects that have a
`public/index.php` on 443, and nothing else: a project served from the root of the
project needs its own block on 443. The wordpress, laravel-rust, laravel-go and
octane drivers write one, so the scan is enough for all four; a vhost you write by hand
needs one too —
same `server` block, with `listen 443 ssl;` and

```
ssl_certificate     /etc/nginx/tls/laserstack.pem;
ssl_certificate_key /etc/nginx/tls/laserstack-key.pem;
```

which is the directory `laser tls` fills in `config/tls/serve`.

## DNS resolution

Nothing to do: `env.example` defaults `SUFFIX` to `localdev.it`, and every name
under that domain resolves to `127.0.0.1` and `::1` for anyone. So every project
of the projects directory answers as `projecta.localdev.it` on the machine that
runs the stack. No `/etc/hosts`, no dnsmasq, nothing installed. The notes behind
that domain are at <https://localdev.it/catch-all-dns.html>.

With a suffix of your own: add `.<SUFFIX>` names in your `/etc/hosts` so Laser
Stack can identify which project you are trying to access. `SUFFIX` comes from
`.env`. For example for `projecta` and `projectb` (directory names), with
`SUFFIX=test`:

```
127.0.0.1  projecta.test
127.0.0.1  projectb.test
```

You can add a dnsmasq config to resolve every `*.<SUFFIX>` to 127.0.0.1
automatically, but that's beyond the scope of this introduction.

## The dashboard

The checkout is one of the projects the stack serves, so Laser Stack has a
dashboard on `laserstack.<SUFFIX>` — `http://laserstack.localdev.it/` with the
default suffix. It needs no vhost and no extra container: the multi-project
vhost serves any `public/index.php` of the projects directory, so the page
answers as soon as `laser up -d` runs, and `laser dashboard` opens it in the
browser of the machine that runs the stack.

It is read-only, and it says what the stack is doing right now:

- the PHP series of the app container and the `config/php<VV>` directory it uses;
- the projects of `PROJECTS_DIRECTORY`, each with its link, the driver
  `laser scan` identifies it by, whether it has an nginx vhost of its own and the
  code its front page answers with;
- one socket test per service, with the answer time and the server version of the
  database, and the difference between a service of an enabled profile that does
  not answer and one whose profile is off;
- the version directories of `config/`, the extensions of the image and the head
  of the CHANGELOG.

It reads the checkout, opens a socket to each service and asks each project for its
front page. It writes nothing, runs no command and never prints a credential.


## Coding agents and MCP

Laser Stack ships a local [MCP](https://modelcontextprotocol.io) server and an
installer for coding agents (Claude Code, Cursor, Codex, GitHub Copilot or any
agent that reads `AGENTS.md`). It is local and stdio-only: no account, no token,
no network listener. The only prerequisite is `python3` with its standard
library, which the MCP server uses.

Machine-readable state, useful in a shell as well:

```
laser list --json        # projects: url, driver, php, services, octane, port, marker
laser status --json      # containers, active profiles, HTTPS, TLS, dashboard URL
laser diagnose --json    # issues with code, message and hint; exit 1 when present
```

`laser diagnose` checks Docker, the projects directory, unknown PHP series, unknown
services in `.laserstack`, a missing TLS certificate, exited or unhealthy containers
and host ports 80/443 held by another stack or process. Codes are stable:
`docker-unavailable`, `projects-directory-missing`, `unknown-php-series`,
`unknown-project-php-series`, `unknown-service`, `tls-missing-certificate`,
`container-unhealthy`, `container-exited`, `port-in-use`.

The MCP server runs over stdin/stdout:

```
laser mcp
```

Tools:

- read-only: `list_projects`, `stack_status`, `project_info`, `project_logs`,
  `versions`, `diagnose`, `get_url` (returns URLs, never opens a browser);
- changes: `stack_up`, `stack_down`, `stack_restart`, `set_project_php`,
  `set_project_services`, `set_project_octane`, `scan`;
- `run` (`artisan`, `composer`, `php`, `node`, `npm`, `test`) is disabled unless the
  server starts with `LASER_MCP_ALLOW_RUN=1` in its environment, requires
  `confirm: true`, and always denies destructive artisan commands (`migrate:fresh`,
  `migrate:reset`, `migrate:refresh`, `migrate:rollback`, `db:wipe`, `schema:drop`,
  `db:drop`, `queue:flush`).

`stack_up` always sets `LASER_UP_NO_DASHBOARD=1`, and `laser up` opens the
dashboard only from an interactive terminal, so an agent-driven start never
opens a browser window. A client can also start the server without the
installer:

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

Install the skill, rules and MCP config for an agent in a project:

```
cd ../myproject
laser agents install --agent claude     # or cursor, codex, copilot, agents
laser agents install --agent claude --no-mcp
laser agents install --agent claude --global   # skill in ~/.claude, prints mcp add
```

- `claude`: `.claude/skills/laserstack/SKILL.md` and `.mcp.json`;
- `cursor`: `.cursor/rules/laserstack.mdc` and `.cursor/mcp.json`;
- `copilot`: `AGENTS.md` block and `.github/mcp.json`;
- `codex`: `AGENTS.md` block and prints `codex mcp add ...`;
- `agents`: `AGENTS.md` block and `.mcp.json` (the default when stdin is not a TTY).

The MCP entry merges into an existing config, keeping other servers. `laser
agent-rules` prints the `AGENTS.md` block without writing anything. The same
material is on the site as `/laserstack/agents.md`, `/laserstack/docs.html`
and `/laserstack/features.html`, and `/laserstack/llms.txt` summarizes the
stack for agents.


## HTTPS

https is on by default: every project answers on 443 as well as on 80, with a
certificate a browser already trusts. `laser up` provisions the certificate when
the stack has never had one, and `HTTPS=off` in `.env` goes back to http only.

```
# in .env
HTTPS=on
```

### The suffix of the stack: a certificate that is already trusted

```
laser tls      # fetch the published certificate of *.localdev.it
laser up -d    # publish 443 and mount it
```

<https://localdev.it/laserstack/tls/> publishes a wildcard certificate for
`*.localdev.it`, issued by a public certificate authority and renewed for you.
`laser tls` downloads it into `config/tls/serve/` and downloads it again when the
copy is within a month of its end of life. Every browser already trusts it —
macOS, Linux, and **the Windows browser of a WSL user** — so there is no
`laser trust` step, no warning page, and nothing to install on a phone.

The key is public on purpose: the stack terminates TLS on your machine, so the
key has to be there, exactly as with `local-ip.co` and `traefik.me`. Two things
follow. Anyone can answer as `*.localdev.it` with a valid certificate, so the
padlock proves nothing about who answers — the name resolves to 127.0.0.1, so in
practice it is your machine. And `*.localdev.it` also covers
`www.localdev.it`, the site. Both are written down in `docs/tls/README.md`.

### A suffix of your own: the CA of this machine signs it

No public certificate can cover `myproject.test` or `myproject.mac`, so the stack
becomes its own authority:

```
laser tls      # create the CA and a certificate that names every project
laser up -d    # publish 443 and mount it
laser trust    # add the CA to the trust store of this machine
```

| platform | what `laser trust` does |
|---|---|
| macOS | `security add-trusted-cert` into the system keychain: one password prompt |
| Linux | `update-ca-certificates`, or `update-ca-trust` on Fedora and Arch |
| WSL | `certutil.exe -addstore -user Root`: the browser runs on Windows, so the CA goes into the store of Windows, in the user store, with no administrator |

`laser trust --remove` takes it out again. One CA per machine covers every
suffix: the suffix lives in the certificate that the CA signs, not in the CA, so a
second suffix needs no second trust step. Firefox keeps its own store: import
`config/tls/ca/laserstack-local-ca.pem` there if you use it.

The certificate names `<SUFFIX>`, `*.<SUFFIX>`, `localhost`, `127.0.0.1` and
every project of the projects directory, because a wildcard over a suffix of one
label (`*.mac`) is refused by macOS and by other verifiers. Add a project, run
`laser tls` again, and its name is in the certificate. `laser scan` writes or
removes the https vhost as `HTTPS` changes, and restarts nginx when it does.

### Checking it without a browser

```
# the published certificate, of the default suffix
curl --resolve laserstack.localdev.it:443:127.0.0.1 https://laserstack.localdev.it/

# the certificate of the CA of this machine, for your own suffix
curl --cacert config/tls/ca/laserstack-local-ca.pem \
  --resolve laserstack.$SUFFIX:443:127.0.0.1 https://laserstack.$SUFFIX/
```

Port 80 keeps serving the projects, and 443 is published only while `HTTPS=on`.
`config/tls/` is not tracked; the published certificate of the site is.

The certificate is renewed and republished by the project itself, so an install
never has to: `laser tls` fetches the published copy, caches it and refreshes it
within a month of its end of life, and falls back to the CA of the machine when
the address is unreachable.

## Contributing

The development documentation lives in [CONTRIBUTING.md](CONTRIBUTING.md): the
layout of the repository, how the stack is put together, how to add a PHP or a
database version, the smoke test, the release process and how to debug a
container.

## License

Laser Stack is open-sourced software licensed under [BSD license](LICENSE.md).

## Social network

Follow us on Twitter as @laserstackphp: https://twitter.com/laserstackphp
