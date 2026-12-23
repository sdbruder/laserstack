#!/bin/bash

# The .laserstack file of a project: KEY=VALUE lines, read and never sourced.
# PHP_VERSION selects the PHP worker of the project. OCTANE=frankenphp adds the
# octane profile (on PHP 8.6). SERVICES lists the stack
# services the project needs (redis, valkey, mysql, mariadb, postgres,
# memcached, elasticsearch, s3, gcs, azure, aws), comma separated. `laser up`
# adds the PHP version and the services of every project to the active
# profiles, on top of the PROFILES of .env.

function laserstack::marker() {
  echo "${1:-.}/.laserstack"
}

# laserstack::get <project path> <KEY>: the value of KEY, empty when the file
# has no such line. Comments and surrounding quotes are not part of the value.
function laserstack::get() {
  local file value
  file="$(laserstack::marker "${1:-.}")"
  [ -f "$file" ] || return 0
  value=$(awk -v key="$2" '
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*#/) next
      pos = index(line, "=")
      if (pos == 0) next
      k = substr(line, 1, pos - 1)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
      if (k != key) next
      print substr(line, pos + 1)
      exit
    }
  ' "$file") || true
  value=$(printf '%s' "$value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  case "$value" in
  \"*\") value=${value#\"} && value=${value%\"} ;;
  \'*\') value=${value#\'} && value=${value%\'} ;;
  esac
  printf '%s' "$value"
}

# laserstack::services <project path>: one service name per line, from the
# SERVICES key. Commas and whitespace separate the names.
function laserstack::services() {
  local raw name
  raw=$(laserstack::get "${1:-.}" SERVICES)
  [ -n "$raw" ] || return 0
  printf '%s\n' "$raw" | tr ', \t' '\n\n\n' | while IFS= read -r name; do
    name=$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    [ -n "$name" ] && printf '%s\n' "$name"
  done
}

# laserstack::set <project path> <KEY> <value>: write or replace KEY=VALUE line
# in .laserstack, keeping every other line. An empty value removes the line,
# and a file with no line left is removed.
function laserstack::set() {
  local path="${1:-.}" key="$2" value="${3-}" file tmp line found=0
  file="$(laserstack::marker "$path")"
  tmp=$(mktemp "${file}.XXXXXX") || return 1
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      if [[ "$line" =~ ^[[:space:]]*${key}= ]]; then
        if [ "$found" -eq 0 ] && [ -n "$value" ]; then
          printf '%s=%s\n' "$key" "$value"
        fi
        found=1
      else
        printf '%s\n' "$line"
      fi
    done <"$file" >"$tmp"
  fi
  if [ -n "$value" ] && [ "$found" -eq 0 ]; then
    printf '%s=%s\n' "$key" "$value" >>"$tmp"
  fi
  if [ ! -s "$tmp" ] || ! grep -q '[^[:space:]]' "$tmp"; then
    rm -f "$tmp" "$file"
  else
    mv "$tmp" "$file"
  fi
}

# laserstack::profiles <projects dir> <stack PHP version>: the profile of every
# PHP worker and every service the projects ask for, one per line.
function laserstack::profiles() {
  local projects_dir="${1:-.}" stack_php="${2:-}" project version service
  for project in "$projects_dir"/*; do
    [ -d "$project" ] || continue
    [ -f "$project/.laserstack" ] || continue
    version=$(laserstack::get "$project" PHP_VERSION)
    if [ -n "$version" ] && [ "$version" != "$stack_php" ]; then
      phpservice_name "$version"
    fi
    # Octane runs in its own container and image, one per PHP series 8.2 to 8.6
    effective="${version:-$stack_php}"
    if octane_supported "$effective" && [ "$(laserstack::get "$project" OCTANE)" == "frankenphp" ]; then
      octaneservice_name "$effective"
    fi
    while IFS= read -r service; do
      [ -n "$service" ] && printf '%s\n' "$service"
    done < <(laserstack::services "$project")
  done
}

# laserstack::known_service <name>: a profile a project may ask for. The PHP
# worker profiles are accepted as well, though `laser use php <version>` and
# PHP_VERSION are the usual way to ask for one.
function laserstack::known_service() {
  case "${1:-}" in
  mysql | mariadb | postgres | redis | valkey | memcached | elasticsearch | s3 | gcs | azure | aws)
    return 0
    ;;
  php[0-9][0-9])
    [ -d "config/php${1#php}" ] || return 1
    return 0
    ;;
  esac
  return 1
}
