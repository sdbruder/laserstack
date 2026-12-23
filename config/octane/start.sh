#!/bin/bash

# The Octane program of a PHP 8.6 container. `laser up` starts it through
# supervisord: in the app container when the stack is PHP 8.6, in the php86
# worker when a project asks for 8.6 on another stack. The program keeps one
# `php artisan octane:start --server=frankenphp` per project that says
# OCTANE=frankenphp in its .laserstack, and stops it again when the marker or
# the project goes. Nothing else is needed after the marker is written: the
# octane vhost of the driver proxies to these servers.
#
# It runs as root in the container and reads the projects directory every two
# seconds. A project of another PHP version, a project whose composer has no
# laravel/octane yet, or a project that ships its own nginx config is left
# alone.

set -u

mode=${1:-app}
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

declare -A pids=() ports=() failed_at=() told=()

function log() {
  printf 'OCTANE: %s\n' "$*"
}

# The container that serves the project by its PHP version: the app container
# when the project runs on the version of the stack, its worker otherwise.
function service_of() {
  local project_path=$1 version
  version=$(octane::version "$project_path")
  if [ "$version" == "${PHP_VERSION:-}" ]; then
    echo app
  else
    phpservice_name "$version"
  fi
}

# True when this program owns the project: it asks for Octane with FrankenPHP,
# on PHP 8.6, and its PHP version selects this container.
function handles() {
  local project_path=$1
  octane::active "$project_path" || return 1
  [ "$(service_of "$project_path")" == "$mode" ] || return 1
  return 0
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
    # the group, so the FrankePHP child of artisan stops with it. Output has the
    # project name in front, in the container log of `laser logs`.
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

log "supervising Octane projects for $mode in $projects (PHP ${PHP_VERSION:-?})"

while true; do
  # stop a server whose project stopped asking for it, or whose port changed
  for project in "${!pids[@]}"; do
    folder="$projects/$project"
    if ! handles "$folder"; then
      log "$project: no longer serves Octane in $mode"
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
    handles "$folder" || continue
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
