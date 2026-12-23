#!/bin/bash

# the names a PHP version has in the config directory, the image and as a
# service. `laser` sources it too; the scan of the app container sources only
# this file, so it has to bring its own copy.
# shellcheck source=/dev/null
source libs/phpseries.sh
# the octane driver reads .laserstack through the same reader as laser
# shellcheck source=/dev/null
source libs/laserstack.sh
# shellcheck disable=SC1091
source libs/genericDriver.sh
# shellcheck disable=SC1091
source libs/laravelrustDriver.sh
# shellcheck disable=SC1091
source libs/laravelGoDriver.sh
# shellcheck disable=SC1091
source libs/octaneDriver.sh
# shellcheck disable=SC1091
source libs/laravelDriver.sh
# shellcheck disable=SC1091
source libs/symfonyDriver.sh
# shellcheck disable=SC1091
source libs/wordpressDriver.sh
# shellcheck disable=SC1091
source libs/multilaravelDriver.sh
# shellcheck disable=SC1091
source libs/phpversionDriver.sh


function echoerr() {
    echo "$@" 1>&2; 
}

# The directory the drivers write their vhosts into, and the one they read
# their templates from. On the host both are config/nginx/http.d, which the app
# container mounts at /etc/nginx/http.d. The scan that the app container runs
# before nginx starts writes into /etc/nginx/sites-enabled instead, which is not
# a mount: the vhosts of the projects are rebuilt at every start, and the config
# directory of the checkout stays as the user left it.
function drivers::nginx_dir() {
    echo "${LASERSTACK_NGINX_DIR:-config/nginx/http.d}"
}

function drivers::templates_dir() {
    echo "${LASERSTACK_NGINX_TEMPLATES:-$(drivers::nginx_dir)}"
}

function drivers::config_hash() {
    dc exec app sh -c "md5sum /etc/nginx/http.d/* 2>/dev/null | md5sum"
}

function drivers::config() {
    local project_dir=${1}
    for driver in generic laravelrust laravelgo wordpress octane laravel symfony ; do
        driverIdentify="${driver}::identify"
        driverConfig="${driver}::config"
        id=$("$driverIdentify" "$project_dir")
        if [ "$id" == "ok" ] ; then
            echoerr "SCAN: $project_dir identified as $driver."
            $driverConfig "$project_dir"
            break
        fi
    done
}

# The walk over the projects, without the hash of the vhosts: the container
# runs this at every nginx start and has no docker to hash with.
function drivers::scan_into() {
    local projects_dir=${1}
    for project in "$projects_dir"/* ; do
        drivers::config "$project"
        # a project can ask for another PHP version than the one of the app
        # container, see libs/phpversionDriver.sh
        phpversion::config "$project"
    done
    # the multi-project vhost comes from multiProjectLaravel.conf.template,
    # supervisord renders it at every nginx start
    multilaravel::config
    # a project that left the projects directory takes the vhost that a driver
    # rendered for it with it
    phpversion::forget "$projects_dir"
    laravelrust::forget "$projects_dir"
    laravelgo::forget "$projects_dir"
    octane::forget "$projects_dir"
}

function drivers::scan_projects() {
    local projects_dir=${1}
    local hash_pre
    local hash_pos

    hash_pre=$(drivers::config_hash)
    drivers::scan_into "$projects_dir"

    hash_pos=$(drivers::config_hash)
    if [ "$hash_pre" == "$hash_pos" ] ; then
        echo 0
    else
        echo 1
    fi
}
