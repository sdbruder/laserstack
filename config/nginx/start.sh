#!/bin/bash

# The nginx program of the app container. Before nginx starts it renders the
# vhosts of the stack from the projects directory: the vhost of every project
# that needs one of its own, and then the multi-project vhost. That is the same
# walk `laser scan` makes on the host, so `laser up -d` serves a Laravel Rust,
# WordPress or other-PHP-version project without a `laser scan` first.
#
# The project vhosts land in /etc/nginx/sites-enabled, which is not a mount: the
# config directory of the checkout stays clean, and a restart rebuilds every
# vhost from the state the projects are in at that moment. The multi-project
# vhost lands in /etc/nginx/laserstack, which nginx.conf includes last: its
# regex matches every name under the suffix, so it would shadow a project vhost
# loaded after it. The drivers and the templates come from the checkout, mounted
# read-only at /opt/laserstack by docker-compose.yml.
#
# The script is the command of supervisord's nginx program, so its last line is
# the nginx it supervises: supervisord restarts both together.

set -u

suffix=${SUFFIX:-localdev.it}
httpd=/etc/nginx/http.d
enabled=/etc/nginx/sites-enabled
core=/etc/nginx/laserstack

mkdir -p /run/nginx "$enabled" "$core"
# the vhosts of an earlier start describe the projects as they were then
rm -f "$enabled"/*.conf "$core"/*.conf

# An app container of an older release has no checkout mounted: the
# multi-project vhost still serves the projects that have a public/index.php.
if [ -d /opt/laserstack/libs ] && [ -d /opt/laserstack/config ]; then
	# A driver renders the https vhost of its project when HTTPS is on, so a
	# stack that says on without the certificate mounted must not: one vhost
	# with a missing certificate keeps nginx from starting at all.
	scan_https=${HTTPS:-on}
	[ -f /etc/nginx/tls/laserstack.pem ] || scan_https=off
	(
		cd /opt/laserstack || exit 1
		export LASERSTACK_NGINX_DIR="$enabled"
		export LASERSTACK_NGINX_TEMPLATES="$httpd"
		export HTTPS="$scan_https"
		# shellcheck source=/dev/null
		source libs/sourcedrivers.sh
		drivers::scan_into /var/www
	) || echo "SCAN: the built-in scan failed, the multi-project vhost still serves the projects" >&2
fi

sed "s/__SUFFIX__/$suffix/g" "$httpd/multiProjectLaravel.conf.template" >"$core/multiProjectLaravel.conf"
if [ -f /etc/nginx/tls/laserstack.pem ]; then
	sed "s/__SUFFIX__/$suffix/g" "$httpd/multiProjectLaravelHttps.conf.template" >"$core/multiProjectLaravelHttps.conf"
fi

exec nginx -g 'daemon off;'
