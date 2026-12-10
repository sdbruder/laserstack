# syntax=docker/dockerfile:1
# Two stages: the development image builds, the production image runs.
ARG PHP_VERSION=8.4

# Build stage: composer, node and npm live here, and none of it ships.
FROM laserstack/app:${PHP_VERSION} AS build
WORKDIR /app

# Dependencies first, so a source edit does not reinstall them.
COPY composer.* ./
RUN composer install --no-dev --no-scripts --no-interaction --prefer-dist --no-progress

COPY package*.json ./
RUN if [ -f package-lock.json ]; then \
      npm ci --no-audit --no-fund; \
    else \
      npm install --no-audit --no-fund; \
    fi

# The rest of the application; .dockerignore keeps .env, vendor and node_modules out.
COPY . .

# Autoloader, package manifest and assets; node_modules is not needed at run time.
RUN composer dump-autoload --no-dev --optimize --classmap-authoritative --no-scripts \
 && php artisan package:discover --ansi \
 && npm run build \
 && rm -rf node_modules

# Runtime stage: nginx, php-fpm, runit, uid 10001.
FROM laserstack/app-prod:${PHP_VERSION}

# Copy as uid 10001, so storage/ and bootstrap/cache/ stay writable.
COPY --from=build --chown=app:app /app /var/www/app

ENV APP_ENV=production \
    APP_DEBUG=false
