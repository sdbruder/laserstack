#!/bin/bash

# The vhost of a Laravel Octane project that runs on FrankenPHP. Octane keeps
# the application in memory: the Octane supervisor of the PHP 8.6 container
# (`config/octane/start.sh`, started by `laser up`) runs
# `php artisan octane:start --server=frankenphp` for the project, and the nginx
# of the app container, which stays the front door, proxies every request to it.
#
# The server listens on OCTANE_PORT of the project .laserstack, then .env, then
# 8000. FrankenPHP is in the PHP 8.6 image only, so the marker is active only
# on PHP 8.6; on another version the project stays on php-fpm.
#
# The marker files are read, never sourced: a project file must not be able to
# run code during a scan.

function octane::marker() {
  laserstack::get "${1:-.}" OCTANE
}

# The PHP version the project runs on: PHP_VERSION of its .laserstack, else
# the version of the stack.
function octane::version() {
  local version
  version=$(laserstack::get "${1:-.}" PHP_VERSION)
  echo "${version:-${PHP_VERSION:-}}"
}

function octane::identify() {
  local project_path=${1}
  if [ -f "$project_path/artisan" ] &&
    [ -f "$project_path/public/index.php" ] &&
    [ "$(octane::marker "$project_path")" == "frankenphp" ]; then
    echo "ok"
  else
    echo "no"
  fi
}

# True when the project is a Laravel project with OCTANE=frankenphp, on the
# PHP 8.6 series (the only image that carries FrankenPHP), and no nginx config
# of its own.
function octane::active() {
  local project_path=${1}
  [ "$(octane::identify "$project_path")" == "ok" ] || return 1
  [ "$(octane::version "$project_path")" == "8.6" ] || return 1
  [ -f "$project_path/laserstack-nginx.conf" ] && return 1
  return 0
}

# The port the Octane server of the project listens on. The .laserstack of the
# stack wins, then .env of the project, then 8000.
function octane::port() {
  local project_path=${1} port
  port=$(awk -F= '/^OCTANE_PORT=/{print $2}' "$project_path/.laserstack" 2>/dev/null | tr -d '[:space:]"'"'"'')
  if [ -z "$port" ]; then
    port=$(awk -F= '/^OCTANE_PORT=/{print $2}' "$project_path/.env" 2>/dev/null | tr -d '[:space:]"'"'"'')
  fi
  case "${port:-}" in
  '' | *[!0-9]*) port=8000 ;;
  esac
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    echo "SCAN: $(basename "$project_path") asks for port $port, which is not a port: using 8000" >&2
    port=8000
  fi
  echo "$port"
}

# The address of the Octane server of a project as nginx of the app container
# reaches it: the app container itself when the project runs on the version of
# the stack, otherwise its PHP worker over the docker network.
function octane::upstream() {
  local project_path=${1} version port
  version=$(octane::version "$project_path")
  port=$(octane::port "$project_path")
  if [ "$version" == "${PHP_VERSION:-}" ]; then
    echo "127.0.0.1:$port"
  else
    echo "$(phpservice_name "$version"):$port"
  fi
}

function octane::config() {
  local project_path=${1:-.} project dir templates rendered https_rendered version port upstream
  project=$(basename "$project_path")
  dir=$(drivers::nginx_dir)
  templates=$(drivers::templates_dir)
  rendered="$dir/$project.conf"
  https_rendered="$dir/$project-https.conf"
  version=$(octane::version "$project_path")

  # FrankenPHP is in the 8.6 image only. On another series the marker switches
  # nothing: the project stays on php-fpm, and a vhost of an earlier scan goes.
  if [ "$version" != "8.6" ]; then
    echoerr "SCAN: $project asks for Octane with FrankenPHP on PHP $version: only PHP 8.6 carries FrankenPHP, serving it through php-fpm"
    octane::remove "$rendered" "$https_rendered"
    return 0
  fi

  # a project that ships its own nginx config wins, as it does for every
  # driver. The generic driver runs first and copies it.
  if [ -f "$project_path/laserstack-nginx.conf" ]; then
    octane::remove "$rendered" "$https_rendered"
    return 0
  fi

  if [ -f "$project_path/composer.json" ] && ! grep -q '"laravel/octane"' "$project_path/composer.json" 2>/dev/null; then
    echoerr "SCAN: $project asks for Octane, but its composer.json does not require laravel/octane: run composer require laravel/octane"
  fi

  port=$(octane::port "$project_path")
  upstream=$(octane::upstream "$project_path")
  if [ "$version" != "${PHP_VERSION:-}" ]; then
    # the project asks for its own PHP 8.6 container. The name is resolved at
    # request time: a worker that is not up fails this project with a 502
    # instead of keeping nginx from starting.
    case ",${PROFILES:-}," in
    *",$(phpservice_name "$version"),"*) ;;
    *)
      echoerr "SCAN: $project asks for Octane on PHP $version, but $(phpservice_name "$version") is not active: run laser up so the stack starts it from .laserstack"
      ;;
    esac
  fi

  sed -e "s/__PROJECT__/$project/g" \
    -e "s/__SUFFIX__/${SUFFIX:-localdev.it}/g" \
    -e "s/__UPSTREAM__/$upstream/g" \
    "$templates/octaneProxyVhost.conf.template" |
    octane::stamp "$project" >"$rendered"
  if [ "${HTTPS:-off}" == "on" ]; then
    sed -e "s/__PROJECT__/$project/g" \
      -e "s/__SUFFIX__/${SUFFIX:-localdev.it}/g" \
      -e "s/__UPSTREAM__/$upstream/g" \
      "$templates/octaneProxyVhostHttps.conf.template" |
      octane::stamp "$project" >"$https_rendered"
  else
    octane::remove "$https_rendered"
  fi
}

# The first line of every file this driver renders. The prefix is its own, so
# the removal of another driver (phpversion, which runs for every project and
# removes the vhost it wrote) never touches this one.
octane_stamp='# rendered by laser scan, octane for '

function octane::stamp() {
  printf '%s%s: do not edit, OCTANE of .laserstack and OCTANE_PORT decide the server\n' "$octane_stamp" "$1"
  cat
}

# octane::remove <file>...: remove the ones this driver wrote
function octane::remove() {
  local file first
  for file in "$@"; do
    [ -f "$file" ] || continue
    read -r first <"$file" || true
    case "${first:-}" in
    "$octane_stamp"*) rm -f "$file" ;;
    esac
  done
  return 0
}

function octane::forget() {
  # octane::forget <projects directory>: the vhosts this driver rendered for
  # projects that are not there any more
  local projects_dir=${1:-.} file first project
  for file in "$(drivers::nginx_dir)"/*.conf; do
    [ -f "$file" ] || continue
    read -r first <"$file" || true
    case "${first:-}" in
    "$octane_stamp"*) ;;
    *) continue ;;
    esac
    project=${first#"$octane_stamp"}
    project=${project%%:*}
    if [ ! -d "$projects_dir/$project" ]; then
      echoerr "SCAN: $project is gone, its vhost goes with it"
      rm -f "$file"
    elif ! octane::active "$projects_dir/$project"; then
      # the marker went, the project moved to another PHP version or the
      # project now ships its own nginx config: the vhost is not its own any
      # more, and the multi-project, phpversion or generic one takes over
      echoerr "SCAN: $project no longer serves Octane, its vhost goes with it"
      rm -f "$file"
    fi
  done
  return 0
}
