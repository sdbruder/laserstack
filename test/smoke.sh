#!/bin/bash
#
# Smoke test of the stack: one "laser up" per PHP version, and one per database
# profile.
#
# Stage "app", for every version it checks:
#
#   - nginx and php-fpm reach the RUNNING state, no nginx emergency in the log
#   - php-fpm runs its workers as the "laser" user
#   - the php.ini of the repository is the file that PHP loads
#   - a project answers over http with the expected PHP version
#   - the dashboard of the checkout answers on laserstack.<SUFFIX> and lists the
#     projects directory
#   - the run writes nothing into config/nginx/http.d of the repository
#
# Stage "php", for every version it checks:
#
#   - two projects of two PHP versions answer at the same time: one from the app
#     container, one from a worker container of another version, both through the
#     one nginx the app container runs
#   - a project without a marker keeps the version of the app container
#   - the worker loads the php.ini of the repository, like the app container
#   - laser php of the project with the marker runs in the container of its
#     version, and laser scan rendered its vhost
#
# Stage "database", for every database profile (mysql, mariadb, postgres) and
# every version it checks:
#
#   - the command of the profile answers: laser mysql, laser psql
#   - the server is the one of the profile, not another one
#   - PHP of the app container reaches the server with PDO, with the host name
#     a project uses (db, mariadb, postgres)
#
# Stage "cache", for every cache profile (redis, valkey, memcached) and every
# version it checks:
#
#   - the client extension is in the app image (the Redis and Memcached classes;
#     valkey uses the Redis class of phpredis)
#   - PHP of the app container writes a value through the server and reads it
#     back, which is what a Laravel cache store does
#
# Stage "cloud", for every cloud emulator profile (s3, gcs, azure, aws):
#
#   - the emulator answers the protocol of its provider from inside the app
#     container, with the credentials a project uses: a bucket and an object
#     through the S3 API of RustFS, the same plus a queue round trip through the
#     AWS API of Floci, a bucket and an object through the JSON API of the
#     Cloud Storage emulator, and a container and a blob through Azurite
#
# The stage runs test/cloud.php, the same file a project can run to prove an
# endpoint of the stack against its own SDK. The four profiles run at once,
# because each emulator listens on ports of its own.
#
# The test does not use port 80 of the host, because another web server (Valet,
# Herd) may hold it. The http check calls curl inside the app container.
#
# The test stops the stack at the end. The .env file and the directory of the
# test project return to their state before the run. The database volumes and
# the images stay.
#
# The test pulls the image of every version it starts, so a stale image of an
# older run cannot fail the test. SMOKE_PULL=0 uses the local images.
#
# Usage: test/smoke.sh [version ...]     default: 7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6
#        SMOKE_DB_PROFILES="mariadb" test/smoke.sh 8.4
#        SMOKE_MYSQL_VERSION=9.7 SMOKE_DB_PROFILES=mysql test/smoke.sh 8.5
#        SMOKE_MARIADB_VERSION=11.8 SMOKE_DB_PROFILES=mariadb test/smoke.sh 8.5
#        SMOKE_POSTGRES_VERSION=18 SMOKE_DB_PROFILES=postgres test/smoke.sh 8.5
#        SMOKE_CACHE_PROFILES=valkey test/smoke.sh 8.4
#        SMOKE_CACHE_PROFILES=memcached test/smoke.sh 8.4
#        SMOKE_CACHE_PROFILES="" test/smoke.sh 8.4      (skip the cache stage)
#        SMOKE_CLOUD_PROFILES="s3 gcs" test/smoke.sh 8.4
#        SMOKE_CLOUD_PROFILES="" test/smoke.sh 8.4      (skip the cloud stage)
#        SMOKE_PULL=0 test/smoke.sh 8.4
#        SMOKE_WORKER_VERSION=8.3 test/smoke.sh 8.5   (partner of the stage php)

set -u

# laser up opens the dashboard in the browser of the user; the test starts the
# stack once per version and profile and must not open a window for each one
export LASER_UP_NO_DASHBOARD=1

laser_dir=$(cd -P -- "$(dirname -- "$0")/.." && pwd -P)
cd "$laser_dir" || exit 1
laser="$laser_dir/laser"
versions="${*:-7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6}"
# an explicit empty value skips the whole stage, so a run can test one stage only
db_profiles="${SMOKE_DB_PROFILES-mysql mariadb postgres}"
# the server version to test per profile. An empty value keeps the version of
# the .env under test, and the compose default when that file has none.
smoke_mysql_version="${SMOKE_MYSQL_VERSION:-}"
smoke_mariadb_version="${SMOKE_MARIADB_VERSION:-}"
smoke_postgres_version="${SMOKE_POSTGRES_VERSION:-}"
# the cache profiles to test against the client extensions of the image. An
# explicit empty value skips the whole stage.
cache_profiles="${SMOKE_CACHE_PROFILES-redis valkey memcached}"
# versions whose image has no client for the cache profiles, so there is
# nothing to test. Every image carries the client, so none is skipped.
cache_skip_versions="${SMOKE_CACHE_SKIP_VERSIONS-}"
# the cloud emulator profiles to test against the protocol of their provider. An
# explicit empty value skips the whole stage.
cloud_profiles="${SMOKE_CLOUD_PROFILES-s3 gcs azure aws}"
# the partner of the two-version stage. An empty value picks another series of
# the list: the one before the version under test, the one after it when there
# is none, so the partner is never the series without a cache client by accident.
worker_version="${SMOKE_WORKER_VERSION:-}"
worker_series="7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6"
worker_project="laser-smoke-worker"
octane_project="laser-smoke-octane"
# the test pulls the images of the version it starts, so a stale image of an
# older run cannot fail the test. SMOKE_PULL=0 keeps the local images.
pull_images="${SMOKE_PULL:-1}"
smoke_project="laser-smoke"
wait_seconds=60
db_wait_seconds=90

fails=0
failed_items=""

# md5sum on Linux, md5 on macOS
if command -v md5sum >/dev/null 2>&1; then
  md5_of() { md5sum "$@" | awk '{print $1}'; }
else
  md5_of() { md5 -q "$@"; }
fi

say() {
  echo "### $*"
}

check() {
  # check <description> <condition-result>
  if [ "$2" == "0" ]; then
    echo "  ok   $1"
  else
    echo "  FAIL $1"
    fails=$((fails + 1))
  fi
}

setenv() {
  # setenv <name> <value>: write NAME=VALUE into the .env the test builds. The
  # line is replaced when the tested file has it, appended when it has not.
  if grep -q "^$1=" .env; then
    printf '%s\n' "$(sed "s/^$1=.*/$1=$2/" .env)" >.env
  else
    echo "$1=$2" >>.env
  fi
}

# The state that the silence of "laser up" hides, printed only when a check of
# the version under test failed: every container of the project, including the
# ones that exited, the log of any of those, and the last lines of the app log,
# which is where an nginx that refused to start says why.
state() {
  local project name
  project=$(basename "$laser_dir")
  echo "  --   .env says: $(sed -n 's/^PHP_VERSION=/PHP_VERSION=/p;s/^PROFILES=/PROFILES=/p' .env | tr '\n' ' ')"
  echo "  --   the containers of the project, exited ones too:"
  docker ps -a --filter "label=com.docker.compose.project=$project" \
    --format '  --   {{.Names}}  {{.Status}}  {{.Image}}' 2>&1
  for name in $(docker ps -a --filter "label=com.docker.compose.project=$project" \
    --filter "status=exited" --format '{{.Names}}' 2>/dev/null); do
    echo "  --   the log of the exited $name:"
    docker logs --tail 12 "$name" 2>&1 | sed 's/^/  --   /'
  done
  echo "  --   laser logs --tail 20 app:"
  "$laser" logs --tail 20 app 2>&1 | tail -20 | sed 's/^/  --   /'
}

cleanup() {
  rm -rf "$projects_dir/$smoke_project" "$projects_dir/$worker_project" "$projects_dir/$octane_project"
  [ -n "${octane_out:-}" ] && rm -rf "$octane_out"
  [ -n "${agent_tmp:-}" ] && rm -rf "$agent_tmp"
  if [ -n "${env_backup:-}" ]; then
    cp "$env_backup" .env
    rm -f "$env_backup"
  fi
}

# laser creates .env from env.example when it is absent
[ -f .env ] || "$laser" help >/dev/null 2>&1
env_backup=$(mktemp)
cp .env "$env_backup"

# shellcheck source=/dev/null
source ./env.example
# shellcheck source=/dev/null
source ./.env
POSTGRES_USER="${POSTGRES_USER:-postgres}"
POSTGRES_DB="${POSTGRES_DB:-postgres}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-postgres}"
projects_dir=$(cd "$PROJECTS_DIRECTORY" && pwd)
trap cleanup EXIT

mkdir -p "$projects_dir/$smoke_project/public"
cat >"$projects_dir/$smoke_project/public/index.php" <<'PHP'
<?php
header('Content-Type: text/plain');
$status = file_get_contents('/proc/self/status');
preg_match('/^Uid:\s+(\d+)\s+(\d+)/m', $status, $uid);
$ini = php_ini_loaded_file();
echo 'php=', PHP_VERSION, ' ini=', $ini, ' inimd5=', md5_file($ini), ' euid=', $uid[1], "\n";
PHP

# the second project of the two-version stage: the same front page, and the
# marker that sends it to a worker container is written per iteration
mkdir -p "$projects_dir/$worker_project/public"
cp "$projects_dir/$smoke_project/public/index.php" "$projects_dir/$worker_project/public/index.php"

# the round trip file of the cloud stage: it lives in test/ and runs inside the
# project of the test, so no check of the stack depends on a file of a project
cp "$laser_dir/test/cloud.php" "$projects_dir/$smoke_project/cloud.php"

echo "smoke test: versions [$versions], database profiles [$db_profiles], cache profiles [${cache_profiles:-none}], cloud profiles [${cloud_profiles:-none}]"
echo "the first run pulls the images of the profiles"

say "stage agent"
if ! command -v python3 >/dev/null 2>&1; then
  check "python3 is available for laser mcp" 1
else
  check "python3 is available for laser mcp" 0
  agent_tmp=$(mktemp -d)

  "$laser" list --json >"$agent_tmp/list.json" 2>/dev/null
  python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert any(p.get("name") == sys.argv[2] for p in d)' \
    "$agent_tmp/list.json" "$smoke_project" 2>/dev/null
  check "laser list --json is valid JSON with the smoke project" "$?"

  "$laser" status --json >"$agent_tmp/status.json" 2>/dev/null
  python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert isinstance(d.get("containers"), list) and isinstance(d.get("active_profiles"), list) and isinstance(d.get("running"), bool)' \
    "$agent_tmp/status.json" 2>/dev/null
  check "laser status --json has containers, active_profiles and running" "$?"

  "$laser" diagnose --json >"$agent_tmp/diagnose.json" 2>/dev/null || true
  python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert isinstance(d.get("ok"), bool) and isinstance(d.get("issues"), list)' \
    "$agent_tmp/diagnose.json" 2>/dev/null
  check "laser diagnose --json has ok and issues" "$?"

  (
    cd "$projects_dir/$smoke_project" || exit 1
    "$laser" agents install --agent claude >/dev/null 2>&1
  )
  check "laser agents install wrote the Claude skill" \
    "$([ -f "$projects_dir/$smoke_project/.claude/skills/laserstack/SKILL.md" ] && echo 0 || echo 1)"

  printf '{"mcpServers":{"other":{"command":"x"}}}\n' >"$projects_dir/$smoke_project/.mcp.json"
  (
    cd "$projects_dir/$smoke_project" || exit 1
    "$laser" agents install --agent claude >/dev/null 2>&1
  )
  python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert "other" in d["mcpServers"] and "laserstack" in d["mcpServers"]' \
    "$projects_dir/$smoke_project/.mcp.json" 2>/dev/null
  check "laser agents install merges the MCP entry and keeps other servers" "$?"

  python3 - "$laser" "$smoke_project" <<'PY' 2>/dev/null
import json
import subprocess
import sys

laser, project = sys.argv[1], sys.argv[2]
proc = subprocess.Popen([laser, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE, text=True, bufsize=1)
def request(i, method, params=None):
    msg = {"jsonrpc": "2.0", "id": i, "method": method}
    if params is not None:
        msg["params"] = params
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()
    return json.loads(proc.stdout.readline())

r = request(1, "initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                              "clientInfo": {"name": "smoke", "version": "1"}})
assert "result" in r, r
r = request(2, "tools/list")
names = {tool["name"] for tool in r["result"]["tools"]}
assert {"list_projects", "stack_status", "diagnose", "stack_up", "run"} <= names, names
r = request(3, "tools/call", {"name": "list_projects", "arguments": {}})
assert not r["result"]["isError"], r
data = json.loads(r["result"]["content"][0]["text"])
assert any(item.get("name") == project for item in data["projects"]), data
proc.stdin.close()
proc.wait(timeout=10)
PY
  check "laser mcp answers initialize, tools/list and list_projects" "$?"
fi

say "stage app"
for version in $versions; do
  say "PHP $version"
  fails_before=$fails
  sed "s/^PHP_VERSION=.*/PHP_VERSION=$version/" "$env_backup" >.env
  # the app container reads SUFFIX at creation and the vhosts are rendered from
  # it, so the built .env always carries the value the test works with
  setenv SUFFIX "$SUFFIX"
  httpd_before=$(ls config/nginx/http.d)

  "$laser" stop >/dev/null 2>&1
  [ "$pull_images" == "1" ] && { "$laser" pull >/dev/null 2>&1 || echo "  --   the pull failed, the local images are used"; }
  "$laser" up >/dev/null 2>&1

  state=""
  for _ in $(seq "$wait_seconds"); do
    state=$("$laser" appexec supervisorctl status 2>/dev/null | grep -cE '^(nginx|php-fpm)\s+RUNNING')
    [ "$state" == "2" ] && break
    sleep 1
  done
  check "nginx and php-fpm are RUNNING" "$([ "$state" == "2" ] && echo 0 || echo 1)"

  log=$("$laser" logs --tail 200 app 2>&1)
  check "no nginx emergency in the log" "$(echo "$log" | grep -qi emerg && echo 1 || echo 0)"

  php_version=$("$laser" appexec php -r 'echo PHP_VERSION;' 2>/dev/null)
  check "PHP is $version (found ${php_version:-nothing})" \
    "$(echo "$php_version" | grep -qE "^$version\.[0-9]" && echo 0 || echo 1)"

  # laser versions prints /etc/laserstack/versions.txt, which the Dockerfiles of
  # laserstack_app write at build time. An image built before that file existed
  # has none, and the command has to say so instead of failing with a cat error:
  # both answers are correct, anything else is not.
  versions_out=$("$laser" versions 2>&1)
  versions_status=$?
  case "$versions_out" in
  "php "*)
    check "laser versions prints the tools of the image ($(echo "$versions_out" | head -3 | tr '\n' ' '))" \
      "$([ "$versions_status" -eq 0 ] && echo 0 || echo 1)"
    ;;
  *"has no /etc/laserstack/versions.txt"*)
    echo "  --   laser versions: the image predates the file, the message is the graceful one"
    check "laser versions reports an image without the file" \
      "$([ "$versions_status" -eq 1 ] && echo 0 || echo 1)"
    ;;
  *)
    check "laser versions answers ($(echo "$versions_out" | head -2 | tr '\n' ' '))" 1
    ;;
  esac

  # busybox ps prints "PID USER TIME COMMAND", the user is the second column
  pool_user=$("$laser" appexec sh -c 'ps aux | grep -F php-fpm | grep -v grep' 2>/dev/null | awk '{print $2}' | grep -c '^laser$')
  check "php-fpm workers run as laser" "$([ "${pool_user:-0}" -gt 0 ] && echo 0 || echo 1)"

  body=$("$laser" appexec curl -sS -m 10 -H "Host: $smoke_project.$SUFFIX" http://127.0.0.1/ 2>/dev/null)
  check "the project answers with PHP $version ($body)" \
    "$(echo "$body" | grep -q "php=$version\." && echo 0 || echo 1)"

  # the checkout is one of the projects, so the catch-all vhost serves the
  # dashboard without a vhost of its own
  # the first render can ask a project before its php-fpm worker answers, and the
  # tile then says grey: a page that reloads itself every 30 s gets three tries,
  # which is a fair question for the code its front page answers with
  dashboard=""
  for _ in $(seq 3); do
    dashboard=$("$laser" appexec curl -sS -m 10 -H "Host: laserstack.$SUFFIX" http://127.0.0.1/ 2>/dev/null)
    echo "$dashboard" | grep -q 'the front page answers 200' && break
    sleep 2
  done
  check "the dashboard of the checkout answers" \
    "$(echo "$dashboard" | grep -q '<title>Laser Stack</title>' && echo 0 || echo 1)"
  check "the dashboard lists the projects directory ($smoke_project)" \
    "$(echo "$dashboard" | grep -q "$smoke_project" && echo 0 || echo 1)"
  # the tile of the project carries the code its front page answered with, which
  # exercises the probe: the dashboard asks every servable project for its front
  # page in the same render
  check "the dashboard reports the code of the project ($smoke_project)" \
    "$(echo "$dashboard" | grep -q 'the front page answers 200' && echo 0 || echo 1)"

  # https is on by default: the same project answers on 443 with a certificate
  # the container trusts. A certificate of the machine itself (an own suffix, or
  # a stack that provisioned one without the network) needs -k, and the line
  # says which of the two it got.
  https_body=$("$laser" appexec curl -sS -m 10 --resolve "$smoke_project.$SUFFIX:443:127.0.0.1" "https://$smoke_project.$SUFFIX/" 2>/dev/null)
  if echo "$https_body" | grep -q "php=$version\."; then
    check "the project answers over https with a trusted certificate" 0
  else
    https_body=$("$laser" appexec curl -ksS -m 10 --resolve "$smoke_project.$SUFFIX:443:127.0.0.1" "https://$smoke_project.$SUFFIX/" 2>/dev/null)
    check "the project answers over https (certificate not trusted here: the CA of the machine)" \
      "$(echo "$https_body" | grep -q "php=$version\." && echo 0 || echo 1)"
  fi

  ini_md5=$(echo "$body" | sed -n 's/.*inimd5=\([0-9a-f]*\).*/\1/p')
  ini_known=$(md5_of config/php*/php.ini 2>/dev/null | grep -c "^$ini_md5$")
  check "PHP loads a php.ini of the repository ($ini_md5)" \
    "$([ -n "$ini_md5" ] && [ "${ini_known:-0}" -gt 0 ] && echo 0 || echo 1)"

  euid=$(echo "$body" | sed -n 's/.*euid=\([0-9]*\).*/\1/p')
  check "the request runs as the laser user (euid $euid)" "$([ "${euid:-0}" == "1000" ] && echo 0 || echo 1)"

  # Laravel Octane with FrankenPHP exists on PHP 8.2 to 8.6, in its own image
  # per series: the app image stays free of frankenphp, and the driver renders a
  # proxy vhost to the octane container of the series of the project for a
  # Laravel project with OCTANE=frankenphp. A marker on another series stays on
  # php-fpm.
  if "$laser" appexec sh -c 'command -v frankenphp >/dev/null' 2>/dev/null; then
    check "the $version app image stays free of frankenphp" 1
  else
    check "the $version app image stays free of frankenphp" 0
  fi
  case "$version" in
  8.2 | 8.3 | 8.4 | 8.5 | 8.6)
    octane_series="$(echo "$version" | tr -d '.')"

    mkdir -p "$projects_dir/$octane_project/public"
    printf '#!/usr/bin/env php\n<?php\n' >"$projects_dir/$octane_project/artisan"
    printf '<?php\n' >"$projects_dir/$octane_project/public/index.php"
    printf 'OCTANE=frankenphp\n' >"$projects_dir/$octane_project/.laserstack"
    # the driver renders the vhost (the container does it in sites-enabled);
    # the host scan writes into a temp dir so the check of the directory at the
    # end of the stage still sees the checkout untouched
    octane_out=$(mktemp -d)
    LASERSTACK_NGINX_DIR="$octane_out" LASERSTACK_NGINX_TEMPLATES="$PWD/config/nginx/http.d" \
      "$laser" scan >/dev/null 2>&1
    octane_vhost="$octane_out/$octane_project.conf"
    octane_vhost_https="$octane_out/$octane_project-https.conf"
    check "laser scan rendered the octane vhost as a proxy to octane$octane_series:8000" \
      "$([ -f "$octane_vhost" ] && grep -q 'proxy_pass http://\$octane' "$octane_vhost" && grep -q "set \$octane octane$octane_series:8000" "$octane_vhost" && echo 0 || echo 1)"
    check "the octane vhost has its https twin" \
      "$([ -f "$octane_vhost_https" ] && echo 0 || echo 1)"
    check "laser list names the octane backend" \
      "$("$laser" list 2>/dev/null | grep "$octane_project" | grep -q 'octane frankenphp' && echo 0 || echo 1)"

    printf 'OCTANE=frankenphp\nPHP_VERSION=8.5\n' >"$projects_dir/$octane_project/.laserstack"
    LASERSTACK_NGINX_DIR="$octane_out" LASERSTACK_NGINX_TEMPLATES="$PWD/config/nginx/http.d" \
      "$laser" scan >/dev/null 2>&1
    check "an octane marker on PHP 8.5 proxies to octane85:8000" \
      "$([ -f "$octane_vhost" ] && grep -q 'set \$octane octane85:8000' "$octane_vhost" && echo 0 || echo 1)"

    printf 'OCTANE=frankenphp\nPHP_VERSION=8.1\n' >"$projects_dir/$octane_project/.laserstack"
    LASERSTACK_NGINX_DIR="$octane_out" LASERSTACK_NGINX_TEMPLATES="$PWD/config/nginx/http.d" \
      "$laser" scan >/dev/null 2>&1
    check "an octane marker on PHP 8.1 falls back to php-fpm" \
      "$([ -f "$octane_vhost" ] && grep -q 'fastcgi_pass' "$octane_vhost" && ! grep -q 'proxy_pass http://\$octane' "$octane_vhost" && echo 0 || echo 1)"

    rm -rf "$projects_dir/$octane_project"
    LASERSTACK_NGINX_DIR="$octane_out" LASERSTACK_NGINX_TEMPLATES="$PWD/config/nginx/http.d" \
      "$laser" scan >/dev/null 2>&1
    check "the octane vhost is gone with the project" \
      "$([ ! -f "$octane_vhost" ] && [ ! -f "$octane_vhost_https" ] && echo 0 || echo 1)"
    rm -rf "$octane_out"
    ;;
  esac

  check "the run wrote nothing into config/nginx/http.d" \
    "$([ "$httpd_before" == "$(ls config/nginx/http.d)" ] && echo 0 || echo 1)"

  [ "$fails" -gt "$fails_before" ] && failed_items="$failed_items app:$version"
  [ "$fails" -gt "$fails_before" ] && state
  "$laser" stop >/dev/null 2>&1
done

say "stage php"
for version in $versions; do
  # the partner: the version before this one in the series, the one after it
  # when there is none. SMOKE_WORKER_VERSION names it outright.
  partner="$worker_version"
  if [ -z "$partner" ]; then
    previous=""
    for candidate in $worker_series; do
      [ "$candidate" == "$version" ] && break
      previous="$candidate"
    done
    [ -z "$previous" ] && previous=$(echo "$worker_series" | awk -v v="$version" '{for (i = 1; i <= NF; i++) if ($i != v) {print $i; exit}}')
    partner="$previous"
  fi
  worker="php$(echo "$partner" | tr -d '.')"
  say "PHP $version with a worker of $partner"
  fails_before=$fails
  # a clean start per version: a container that an earlier stage stopped keeps
  # the network it was created in, and a worker of it may not come back, which
  # has nothing to do with the version under test
  "$laser" down >/dev/null 2>&1
  sed -e "s/^PHP_VERSION=.*/PHP_VERSION=$version/" -e "s/^PROFILES=.*/PROFILES=$worker/" "$env_backup" >.env
  setenv SUFFIX "$SUFFIX"
  printf 'PHP_VERSION=%s\n' "$partner" >"$projects_dir/$worker_project/.laserstack"
  [ "$pull_images" == "1" ] && { "$laser" pull >/dev/null 2>&1 || echo "  --   the pull failed, the local images are used"; }
  "$laser" up >/dev/null 2>&1
  "$laser" scan >/dev/null 2>&1

  # both answers come through the one nginx of the app container: the project
  # without a marker from its own php-fpm, the other one from the worker
  app_body=$("$laser" appexec curl -sS -m 10 -H "Host: $smoke_project.$SUFFIX" http://127.0.0.1/ 2>/dev/null)
  check "the project without a marker answers with PHP $version ($app_body)" \
    "$(echo "$app_body" | grep -q "php=$version\." && echo 0 || echo 1)"

  worker_body=""
  for _ in $(seq "$wait_seconds"); do
    worker_body=$("$laser" appexec curl -sS -m 10 -H "Host: $worker_project.$SUFFIX" http://127.0.0.1/ 2>/dev/null)
    echo "$worker_body" | grep -q "php=$partner\." && break
    sleep 1
  done
  check "the project with .laserstack answers with PHP $partner ($worker_body)" \
    "$(echo "$worker_body" | grep -q "php=$partner\." && echo 0 || echo 1)"

  # the worker mounts the php.ini of the version as well, which is what makes a
  # project behave the same in either container
  worker_ini_md5=$(echo "$worker_body" | sed -n 's/.*inimd5=\([0-9a-f]*\).*/\1/p')
  worker_ini_known=$(md5_of config/php*/php.ini 2>/dev/null | grep -c "^$worker_ini_md5$")
  check "PHP of the worker loads a php.ini of the repository ($worker_ini_md5)" \
    "$([ -n "$worker_ini_md5" ] && [ "${worker_ini_known:-0}" -gt 0 ] && echo 0 || echo 1)"

  # laser php follows the project you are in
  cli_version=$( (cd "$projects_dir/$worker_project" && "$laser" php -r 'echo PHP_VERSION;') 2>/dev/null)
  check "laser php of the marker project runs PHP $partner (found ${cli_version:-nothing})" \
    "$(echo "$cli_version" | grep -qE "^$partner\.[0-9]" && echo 0 || echo 1)"

  check "laser scan rendered the vhost of the marker project" \
    "$([ -f "config/nginx/http.d/$worker_project.conf" ] && echo 0 || echo 1)"

  [ "$fails" -gt "$fails_before" ] && failed_items="$failed_items php:$version+$partner"
  [ "$fails" -gt "$fails_before" ] && state
  # the marker leaves with the stage, and the scan removes its vhost again
  rm -f "$projects_dir/$worker_project/.laserstack"
  "$laser" scan >/dev/null 2>&1
  check "the vhost of the marker project is gone again" \
    "$([ ! -f "config/nginx/http.d/$worker_project.conf" ] && echo 0 || echo 1)"
  "$laser" stop >/dev/null 2>&1
done
"$laser" down >/dev/null 2>&1

# pdo <description> <fsn> <user> <password> <query>
pdo() {
  local out=""
  # the entrypoint of a fresh volume starts a temporary server, stops it and
  # starts the real one, so the first connection of the app container can land
  # in the gap between the two
  for _ in $(seq "$db_wait_seconds"); do
    out=$("$laser" appexec php -r "\$p=new PDO('$2','$3','$4');echo \$p->query(\"$5\")->fetchColumn();" 2>&1 | tr '\n' ' ' | tr -s ' ')
    if echo "$out" | grep -qE '^[0-9]+\.'; then
      break
    fi
    sleep 1
  done
  check "$1 (${out:0:120})" "$(echo "$out" | grep -qE '^[0-9]+\.' && echo 0 || echo 1)"
}

# dbcheck <profile> <version>
dbcheck() {
  local profile="$1" version="$2" host user pass dbname out

  case "$profile" in
  mysql)
    host=db user="${DB_USERNAME:-root}" pass="${DB_PASSWORD:-root}" dbname="${DB_DATABASE:-}"
    ;;
  mariadb)
    host=mariadb user="${MARIADB_USER:-root}" pass="${MARIADB_PASSWORD:-root}" dbname="${MARIADB_DATABASE:-}"
    ;;
  postgres)
    host=postgres user="$POSTGRES_USER" pass="$POSTGRES_PASSWORD" dbname="$POSTGRES_DB"
    ;;
  esac

  for _ in $(seq "$db_wait_seconds"); do
    case "$profile" in
    postgres) out=$("$laser" psql -c 'select version();' 2>/dev/null | grep 'PostgreSQL') ;;
    *) out=$("$laser" mysql -e 'select version();' 2>/dev/null | tail -1) ;;
    esac
    [ -n "$out" ] && break
    sleep 1
  done

  case "$profile" in
  postgres)
    check "laser psql answers ($out)" "$(echo "$out" | grep -q PostgreSQL && echo 0 || echo 1)"
    ;;
  mysql)
    check "laser mysql answers with mysql ($out)" \
      "$(echo "$out" | grep -qE '^[0-9]+\.[0-9]+' && ! echo "$out" | grep -q MariaDB && echo 0 || echo 1)"
    ;;
  mariadb)
    check "laser mysql answers with mariadb ($out)" "$(echo "$out" | grep -q MariaDB && echo 0 || echo 1)"
    ;;
  esac

  if [ "$profile" == "postgres" ]; then
    pdo "PHP reaches postgres as $user" "pgsql:host=$host;dbname=$dbname" "$user" "$pass" \
      "select current_setting('server_version')"
  else
    pdo "PHP reaches $host as $user" "mysql:host=$host;dbname=$dbname" "$user" "$pass" "select version()"
    # the mariadb profile answers to "db" as well, the name projects use
    [ "$profile" == "mariadb" ] && pdo "PHP reaches mariadb by the name db" \
      "mysql:host=db;dbname=$dbname" "$user" "$pass" "select version()"
    # and both profiles answer to the name of their engine, so a project can say
    # which one it needs
    [ "$profile" == "mysql" ] && pdo "PHP reaches mysql by the name mysql" \
      "mysql:host=mysql;dbname=$dbname" "$user" "$pass" "select version()"
  fi
}

say "stage database"
for profile in $db_profiles; do
  say "database $profile"
  "$laser" down >/dev/null 2>&1
  for version in $versions; do
    fails_before=$fails
    case "$profile" in
    mysql) db_var=MYSQL_VERSION db_ver="${smoke_mysql_version:-${MYSQL_VERSION:-8.4}}" ;;
    mariadb) db_var=MARIADB_VERSION db_ver="${smoke_mariadb_version:-${MARIADB_VERSION:-10.11}}" ;;
    postgres) db_var=POSTGRES_VERSION db_ver="${smoke_postgres_version:-${POSTGRES_VERSION:-15.1}}" ;;
    esac
    echo "  -- PHP $version, profile $profile, $db_var=$db_ver"
    sed -e "s/^PHP_VERSION=.*/PHP_VERSION=$version/" -e "s/^PROFILES=.*/PROFILES=$profile/" "$env_backup" >.env
    setenv SUFFIX "$SUFFIX"
    setenv "$db_var" "$db_ver"
    # the data volume of a database carries its version in the name, so a run
    # with another version gets its own data directory: this test never has to
    # remove a volume, which would destroy the data of the other profiles
    [ "$pull_images" == "1" ] && { "$laser" pull >/dev/null 2>&1 || echo "  --   the pull failed, the local images are used"; }
    "$laser" up >/dev/null 2>&1
    dbcheck "$profile" "$version"
    [ "$fails" -gt "$fails_before" ] && failed_items="$failed_items $profile:$version"
    [ "$fails" -gt "$fails_before" ] && state
    "$laser" stop >/dev/null 2>&1
  done
  "$laser" down >/dev/null 2>&1
done

# cachecheck <profile>: the extension of the image talks to the server, which
# is the whole point of the profile: a Laravel cache store needs the class.
cachecheck() {
  local profile="$1" out=""

  case "$profile" in
  redis | valkey)
    for _ in $(seq "$db_wait_seconds"); do
      out=$("$laser" appexec php -r "\$r=new Redis();\$r->connect('$profile',6379);\$r->set('laser','smoke');echo \$r->get('laser');" 2>&1 | tr '\n' ' ' | tr -s ' ')
      [ "$out" == "smoke" ] && break
      sleep 1
    done
    check "PHP of the image reaches $profile with the Redis class (${out:0:120})" \
      "$([ "$out" == "smoke" ] && echo 0 || echo 1)"
    ;;
  memcached)
    for _ in $(seq "$db_wait_seconds"); do
      out=$("$laser" appexec php -r "\$m=new Memcached();\$m->addServer('memcached',11211);\$m->set('laser','smoke',30);echo \$m->get('laser');" 2>&1 | tr '\n' ' ' | tr -s ' ')
      [ "$out" == "smoke" ] && break
      sleep 1
    done
    check "PHP of the image reaches memcached with the Memcached class (${out:0:120})" \
      "$([ "$out" == "smoke" ] && echo 0 || echo 1)"
    ;;
  *) echo "  --   $profile is not a cache profile of the test" ;;
  esac
}

say "stage cache"
for profile in $cache_profiles; do
  say "cache $profile"
  "$laser" down >/dev/null 2>&1
  for version in $versions; do
    case " $cache_skip_versions " in
    *" $version "*)
      echo "  -- PHP $version, profile $profile: skipped, the image has no client for it"
      continue
      ;;
    esac
    fails_before=$fails
    echo "  -- PHP $version, profile $profile"
    sed -e "s/^PHP_VERSION=.*/PHP_VERSION=$version/" -e "s/^PROFILES=.*/PROFILES=$profile/" "$env_backup" >.env
    setenv SUFFIX "$SUFFIX"
    [ "$pull_images" == "1" ] && { "$laser" pull >/dev/null 2>&1 || echo "  --   the pull failed, the local images are used"; }
    "$laser" up >/dev/null 2>&1
    cachecheck "$profile"
    [ "$fails" -gt "$fails_before" ] && failed_items="$failed_items $profile:$version"
    [ "$fails" -gt "$fails_before" ] && state
    "$laser" stop >/dev/null 2>&1
  done
  "$laser" down >/dev/null 2>&1
done

# cloudcheck <service>: the emulator of the profile answers the protocol of its
# provider from inside the app container, with the credentials a project uses.
# test/cloud.php signs its requests the way the SDK of the provider does.
cloudcheck() {
  local service="$1" out=""

  for _ in $(seq "$db_wait_seconds"); do
    out=$("$laser" appexec php "/var/www/$smoke_project/cloud.php" "$service" 2>&1 | tr '\n' ' ' | tr -s ' ')
    case "$out" in
    *"ok $service"*) break ;;
    esac
    sleep 1
  done
  check "PHP reaches $service with the protocol of its provider (${out:0:160})" \
    "$(echo "$out" | grep -q "ok $service" && echo 0 || echo 1)"
}

say "stage cloud"
if [ -n "$cloud_profiles" ]; then
  "$laser" down >/dev/null 2>&1
  # one version serves this stage: the emulator is the subject, not the PHP
  # version of the client that talks to it
  cloud_version="${versions%% *}"
  echo "  -- PHP $cloud_version, profiles ${cloud_profiles// /,}"
  sed -e "s/^PHP_VERSION=.*/PHP_VERSION=$cloud_version/" \
    -e "s/^PROFILES=.*/PROFILES=${cloud_profiles// /,}/" "$env_backup" >.env
  setenv SUFFIX "$SUFFIX"
  [ "$pull_images" == "1" ] && { "$laser" pull >/dev/null 2>&1 || echo "  --   the pull failed, the local images are used"; }
  "$laser" up >/dev/null 2>&1
  for service in $cloud_profiles; do
    fails_before=$fails
    cloudcheck "$service"
    [ "$fails" -gt "$fails_before" ] && failed_items="$failed_items cloud:$service"
    [ "$fails" -gt "$fails_before" ] && state
  done
  "$laser" down >/dev/null 2>&1
fi

say "result"
if [ "$fails" -eq 0 ]; then
  echo "all checks passed"
else
  echo "$fails check(s) failed on:$failed_items"
fi
[ "$fails" -eq 0 ]
