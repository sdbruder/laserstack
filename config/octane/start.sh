#!/bin/bash

# An Octane container of the stack (`laserstack/octane:8.x`, one per PHP series
# 8.2 to 8.6). It runs as the command of its octane service, started by
# `laser up` when a project says OCTANE=frankenphp in its .laserstack. The
# runner keeps one `php artisan octane:start --server=frankenphp` per marked
# project of its PHP series and stops it again when the marker or the project
# goes; the octane vhost of the driver proxies to these servers.
#
# It reads the projects directory every second. A project of another PHP
# version, a project whose composer has no laravel/octane yet, or a project that
# ships its own nginx config is left alone.

set -u

root=${LASERSTACK_ROOT:-/opt/laserstack}
projects=${LASERSTACK_PROJECTS:-/var/www}
interval=${LASERSTACK_OCTANE_INTERVAL:-1}
state=${LASERSTACK_OCTANE_STATE:-/run/octane}
mkdir -p "$state"

# shellcheck source=/dev/null
source "$root/libs/phpseries.sh"
# shellcheck source=/dev/null
source "$root/libs/laserstack.sh"
# shellcheck source=/dev/null
source "$root/libs/octaneDriver.sh"

# The PHP series of this image: only projects on this series belong here.
series=$(php -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;' 2>/dev/null || true)
case "$series" in
8.2 | 8.3 | 8.4 | 8.5 | 8.6) ;;
*)
  echo "OCTANE: unsupported PHP series '$series' in this image" >&2
  exit 1
  ;;
esac

declare -A pids=() ports=() failed_at=() told=()

function log() {
  printf 'OCTANE: %s\n' "$*"
}

# True when the project belongs to this container: it asks for Octane and its
# effective PHP version is the series of this image.
function mine() {
  local project_path=$1
  octane::active "$project_path" 2>/dev/null || return 1
  [ "$(octane::version "$project_path")" == "$series" ]
}

# Only a project with the Octane package installed has a server to start. A
# project that is still installing it waits here; the loop starts it when
# composer has written the autoload and the package manifest, not when the
# files of the package appear in vendor (artisan has no octane command yet).
function installed() {
  local project_path=$1
  [ -f "$project_path/vendor/laravel/octane/composer.json" ] || return 1
  grep -qF 'Laravel\\Octane' "$project_path/vendor/composer/autoload_psr4.php" 2>/dev/null || return 1
  if [ -f "$project_path/bootstrap/cache/packages.php" ]; then
    grep -qF 'Laravel\\Octane' "$project_path/bootstrap/cache/packages.php" 2>/dev/null || return 1
  fi
  return 0
}

# A PID is alive while /proc still lists it and it is not a zombie: bash reaps
# its own children, but kill -0 says yes to a zombie.
function alive() {
  local pid=$1
  [ -r "/proc/$pid/status" ] || return 1
  ! grep -q '^State:[[:space:]]*Z' "/proc/$pid/status" 2>/dev/null
}

function start_server() {
  local project=$1 folder=$2 port=$3 pid
  (
    cd "$folder" || exit 1
    # setsid gives the server a process group of its own: the stop path signals
    # the group, so the FrankenPHP child of artisan stops with it. Output has the
    # project name in front, in the log of the octane container (`laser logs octane`).
    exec setsid php artisan octane:start --server=frankenphp --host=0.0.0.0 --port="$port" \
      > >(while IFS= read -r line; do printf '[octane:%s] %s\n' "$project" "$line"; done) 2>&1
  ) &
  pid=$!
  pids[$project]=$pid
  ports[$project]=$port
  printf '%s\n' "$pid" >"$state/$project.pid"
  printf '%s\n' "$port" >"$state/$project.port"
  log "$project: starting on port $port (pid $pid)"
}

function stop_server() {
  local project=$1 pid=${pids[$project]:-} i
  if [ -n "$pid" ]; then
    log "$project: stopping (pid $pid)"
    kill -TERM -- "-$pid" 2>/dev/null || true
    for i in 1 2 3 4 5 6 7 8 9 10; do
      alive "$pid" || break
      sleep 0.5
    done
    if alive "$pid"; then
      kill -KILL -- "-$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
  fi
  unset 'pids[$project]' 'ports[$project]'
  rm -f "$state/$project.pid" "$state/$project.port"
}

function shutdown() {
  local project pid
  for project in "${!pids[@]}"; do
    pid=${pids[$project]}
    kill -TERM -- "-$pid" 2>/dev/null || true
  done
  sleep 0.5
  for project in "${!pids[@]}"; do
    pid=${pids[$project]}
    if alive "$pid"; then kill -KILL -- "-$pid" 2>/dev/null || true; fi
  done
  exit 0
}

trap shutdown TERM INT

log "supervising Octane projects of PHP $series in $projects (stack PHP ${PHP_VERSION:-?})"

while true; do
  # stop a server whose project stopped asking for it, or whose port changed
  for project in "${!pids[@]}"; do
    folder="$projects/$project"
    if ! mine "$folder"; then
      log "$project: no longer asks for Octane on PHP $series"
      stop_server "$project"
      unset 'failed_at[$project]' 'told[$project]'
      continue
    fi
    port=$(octane::port "$folder")
    if [ "$port" != "${ports[$project]}" ]; then
      log "$project: OCTANE_PORT is now $port, restarting"
      stop_server "$project"
      unset 'failed_at[$project]' 'told[$project]'
      continue
    fi
    if ! alive "${pids[$project]}"; then
      wait "${pids[$project]}" 2>/dev/null || true
      log "$project: the server exited, retrying in 5 seconds"
      stop_server "$project"
      failed_at[$project]=$(($(date +%s) + 5))
    fi
  done

  # start the projects that are ready and have no server
  now=$(date +%s)
  for folder in "$projects"/*; do
    [ -d "$folder" ] || continue
    [ -f "$folder/.laserstack" ] || continue
    project=$(basename "$folder")
    [ -n "${pids[$project]:-}" ] && continue
    mine "$folder" || continue
    if ! installed "$folder"; then
      if [ -z "${told[$project]:-}" ] && grep -q '"laravel/octane"' "$folder/composer.json" 2>/dev/null; then
        log "$project: laravel/octane is not installed yet, waiting for vendor"
        told[$project]=1
      fi
      continue
    fi
    if [ -n "${failed_at[$project]:-}" ] && [ "$now" -lt "${failed_at[$project]}" ]; then
      continue
    fi
    port=$(octane::port "$folder")
    other=
    for running in "${!pids[@]}"; do
      if [ "$running" != "$project" ] && [ "${ports[$running]}" == "$port" ]; then
        other=$running
        break
      fi
    done
    if [ -n "$other" ]; then
      if [ -z "${told[$project]:-}" ]; then
        log "$project: port $port is already used by $other; set OCTANE_PORT in .laserstack or .env"
        told[$project]=port
      fi
      continue
    fi
    unset 'told[$project]'
    start_server "$project" "$folder" "$port"
  done

  sleep "$interval"
done
