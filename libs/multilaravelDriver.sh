#!/bin/bash

function multilaravel::identify() {
	echo "no"
}

function multilaravel::https_vhost() {
	# The multi-project vhosts are rendered by the nginx program of the
	# container (config/nginx/start.sh) into /etc/nginx/laserstack, which
	# nginx.conf includes after http.d and sites-enabled: the regex of the
	# multi-project vhost matches every name under the suffix, so a per-project
	# vhost has to come first.
	#
	# A copy that an earlier version of the stack rendered in this directory
	# has to go: it would be included before a per-project vhost and shadow it.
	rm -f "$(drivers::nginx_dir)/multiProjectLaravelHttps.conf"
}

function multilaravel::config() {

	# The multi-project config is not a project config: the nginx program of
	# the container renders it from
	# config/nginx/http.d/multiProjectLaravel.conf.template at every start. A
	# laser scan must not write a second copy of this vhost: two default
	# servers make nginx fail with "a duplicate default server".

	:
	multilaravel::https_vhost
}
