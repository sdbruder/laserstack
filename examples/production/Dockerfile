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

ARG PHP_VERSION=8.4

# 1. Build: install PHP and front-end dependencies, compile the assets.
FROM laserstack/app:${PHP_VERSION} AS build

WORKDIR /app

# Dependencies first, so a source change does not reinstall them.
COPY composer.* ./
RUN composer install --no-dev --no-scripts --no-interaction --prefer-dist --no-progress

COPY package*.json ./
RUN if [ -f package-lock.json ]; then \
      npm ci --no-audit --no-fund; \
    else \
      npm install --no-audit --no-fund; \
    fi

# The application, without the paths .dockerignore removes.
COPY . .

RUN composer dump-autoload --no-dev --optimize --classmap-authoritative --no-scripts \
 && php artisan package:discover --ansi \
 && npm run build \
 && rm -rf node_modules

# 2. Run: the production image of the same series, with the built application.
FROM laserstack/app-prod:${PHP_VERSION}

# The image already has /var/www/app, uid 10001 and the document root in
# public/. Copy as that user so storage and bootstrap/cache stay writable.
COPY --from=build --chown=app:app /app /var/www/app

ENV APP_ENV=production \
    APP_DEBUG=false
