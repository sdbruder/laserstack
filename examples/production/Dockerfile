# syntax=docker/dockerfile:1
#
# Build one Laravel application with the Laser Stack development image, then
# copy the result into the lean production image of the same PHP series.
#
#   docker build --build-arg PHP_VERSION=8.4 -t myapp:latest .
#   docker run --init -p 8080:8080 --env-file .env.production myapp:latest
#
# The build stage has composer, node, npm and yarn. The runtime stage has none
# of them: nginx, php-fpm, runit and the PHP extensions.

# One value selects both images. Keep the series the application runs on, and
# pass the same value to both stages so the runtime matches the build.
ARG PHP_VERSION=8.4

# 1. Build: a throwaway stage with the workstation tools. Nothing in it ships
# except the files copied into the runtime stage below.
FROM laserstack/app:${PHP_VERSION} AS build

# The application root inside the build stage. The build context (the
# directory of this Dockerfile) is copied here.
WORKDIR /app

# Dependencies first. COPY composer.* ./ copies composer.json and
# composer.lock (the wildcard matches both), and nothing else. A source edit
# later leaves this layer cached, so composer does not run again.
COPY composer.* ./
# --no-dev leaves test and debug packages out. --no-scripts waits: artisan and
# the application files are not in the image yet. --prefer-dist downloads
# archives instead of cloning.
RUN composer install --no-dev --no-scripts --no-interaction --prefer-dist --no-progress

# The same cache trick for the front end: package.json and its lock file.
COPY package*.json ./
# npm ci installs exactly the lock file; npm install is the fallback for a
# project that has no package-lock.json yet.
RUN if [ -f package-lock.json ]; then \
      npm ci --no-audit --no-fund; \
    else \
      npm install --no-audit --no-fund; \
    fi

# The rest of the application. This is the build context: the directory of
# this Dockerfile, usually the application root. .dockerignore filters it, so
# .env, vendor, node_modules and the caches stay out; the dependency
# directories installed above are therefore not overwritten. It comes after
# the two dependency steps on purpose: edit a source file and only this layer
# and the ones below it rebuild.
COPY . .

# Regenerate the autoloader for the production packages, then the package
# manifest (the cache excluded by .dockerignore may name providers that
# --no-dev removed), then the front-end assets. Remove node_modules at the
# end: the runtime stage does not need it, and the next COPY would carry it.
RUN composer dump-autoload --no-dev --optimize --classmap-authoritative --no-scripts \
 && php artisan package:discover --ansi \
 && npm run build \
 && rm -rf node_modules

# 2. Run: the production image of the same series. It has nginx, php-fpm and
# runit, no composer, no node, no Xdebug, and it runs as uid 10001.
FROM laserstack/app-prod:${PHP_VERSION}

# Copy only the finished application from the build stage. /var/www/app is
# the application root (public/ is the document root), and it already exists
# in the image. --chown=app:app makes the files belong to uid 10001, so
# storage/ and bootstrap/cache/ stay writable by php-fpm.
COPY --from=build --chown=app:app /app /var/www/app

# Production defaults. APP_KEY, DB_* and the rest belong to the environment,
# not to the image: pass them with --env-file or your orchestrator.
ENV APP_ENV=production \
    APP_DEBUG=false
