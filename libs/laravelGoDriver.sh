#!/bin/bash

# The vhost of a Laravel Go project. The framework compiles to a binary that
# runs its own HTTP server on Go's net/http, so this stack does not serve it
# through php-fpm: nginx is the front door, and the server the project runs is
# the backend.
#
# The server runs on the machine that runs the stack, not in the app container,
# which is why the vhost proxies to host.docker.internal. The port is the one
# the server listens on: SERVER_PORT of the project .env, which the framework
# reads itself, or GO_PORT in .laserstack, or 8000, the framework default.
#
# The marker files are read, never sourced: a project file must not be able to
# run code during a scan.

function laravelgo::identify() {
	local project_path=${1}
	# the framework module, required directly, in a require block, or through a
	# replace of its own
	if [ -f "$project_path/go.mod" ] &&
		grep -Eq '(^|[[:space:]])go\.laravel\.com([[:space:]]|$)' "$project_path/go.mod" 2>/dev/null; then
		echo "ok"
	else
		echo "no"
	fi
}

# The port the server of the project listens on. The .laserstack of the stack
# wins, then the .env the framework reads, then the framework default.
function laravelgo::port() {
	local project_path=${1} port
	port=$(awk -F= '/^GO_PORT=/{print $2}' "$project_path/.laserstack" 2>/dev/null | tr -d '[:space:]"'"'"'')
	if [ -z "$port" ]; then
		port=$(awk -F= '/^SERVER_PORT=/{print $2}' "$project_path/.env" 2>/dev/null | tr -d '[:space:]"'"'"'')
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

function laravelgo::config() {
	local project_path=${1:-.} project dir templates rendered https_rendered port
	project=$(basename "$project_path")
	dir=$(drivers::nginx_dir)
	templates=$(drivers::templates_dir)
	rendered="$dir/$project.conf"
	https_rendered="$dir/$project-https.conf"
	port=$(laravelgo::port "$project_path")

	# a project that ships its own nginx config decides the upstream itself, and
	# the generic driver is the one that copies it. This removes a vhost an
	# earlier scan of this driver wrote before the file appeared.
	if [ -f "$project_path/laserstack-nginx.conf" ]; then
		laravelgo::remove "$rendered" "$https_rendered"
		return 0
	fi

	sed -e "s/__PROJECT__/$project/g" \
		-e "s/__SUFFIX__/${SUFFIX:-localdev.it}/g" \
		-e "s/__PORT__/$port/g" \
		"$templates/projectProxyVhost.conf.template" |
		laravelgo::stamp "$project" >"$rendered"
	if [ "${HTTPS:-off}" == "on" ]; then
		sed -e "s/__PROJECT__/$project/g" \
			-e "s/__SUFFIX__/${SUFFIX:-localdev.it}/g" \
			-e "s/__PORT__/$port/g" \
			"$templates/projectProxyVhostHttps.conf.template" |
			laravelgo::stamp "$project" >"$https_rendered"
	else
		laravelgo::remove "$https_rendered"
	fi
}

# The first line of every file this driver renders. The prefix is its own, so
# the removal of another driver (phpversion, which runs for every project and
# removes the vhost it wrote) never touches the vhost of a Laravel Go project.
laravelgo_stamp='# rendered by laser scan, laravel-go for '

function laravelgo::stamp() {
	printf '%s%s: do not edit, SERVER_PORT of the .env or GO_PORT of .laserstack decides the port\n' "$laravelgo_stamp" "$1"
	cat
}

# laravelgo::remove <file>...: remove the ones this driver wrote
function laravelgo::remove() {
	local file first
	for file in "$@"; do
		[ -f "$file" ] || continue
		read -r first <"$file" || true
		case "${first:-}" in
		"$laravelgo_stamp"*) rm -f "$file" ;;
		esac
	done
	return 0
}

function laravelgo::forget() {
	# laravelgo::forget <projects directory>: the vhosts this driver rendered
	# for projects that are not there any more
	local projects_dir=${1:-.} file first project
	for file in "$(drivers::nginx_dir)"/*.conf; do
		[ -f "$file" ] || continue
		read -r first <"$file" || true
		case "${first:-}" in
		"$laravelgo_stamp"*) ;;
		*) continue ;;
		esac
		project=${first#"$laravelgo_stamp"}
		project=${project%%:*}
		if [ ! -d "$projects_dir/$project" ]; then
			echoerr "SCAN: $project is gone, its vhost goes with it"
			rm -f "$file"
		fi
	done
	return 0
}
