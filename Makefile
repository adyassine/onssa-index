# ============================================================================
#  ONSSA index — deployment
#
#  Run this ON the EC2 instance, from the project folder (/var/www/onssa-index).
#  PHP, php-fpm and Composer are assumed to be already installed.
#
#  Usage:
#     make deploy    # full setup: nginx + composer install + cache
#     make update    # pull latest changes and clean the cache
# ============================================================================

DEPLOY_PATH  ?= $(CURDIR)
PHP_VERSION  ?= 8.4
DOMAIN       ?= onssa-index.dayflowers.ma
PHP_SOCK     := /run/php/php$(PHP_VERSION)-fpm.sock

.DEFAULT_GOAL := deploy

.PHONY: deploy
deploy: ## Configure nginx, composer install, warm production cache
	@echo "==> Configuring nginx…"
	sed -e 's|__DOMAIN__|$(DOMAIN)|g' \
	    -e 's|__ROOT__|$(DEPLOY_PATH)|g' \
	    -e 's|__PHP_SOCK__|$(PHP_SOCK)|g' \
	    deploy/nginx.conf | sudo tee /etc/nginx/sites-available/onssa.conf >/dev/null
	sudo ln -sf /etc/nginx/sites-available/onssa.conf /etc/nginx/sites-enabled/onssa.conf
	sudo rm -f /etc/nginx/sites-enabled/default
	sudo nginx -t && sudo systemctl reload nginx

	@echo "==> Installing PHP dependencies…"
	composer install --no-dev --optimize-autoloader --no-interaction --prefer-dist

	@echo "==> Warming production cache…"
	APP_ENV=prod php bin/console cache:clear --no-debug
	APP_ENV=prod php bin/console cache:warmup --no-debug
	sudo chown -R www-data:www-data var

	@echo "==> Deployed."

.PHONY: update
update: ## Pull the latest changes and clean the cache
	@echo "==> Pulling latest changes…"
	git pull --ff-only

	@echo "==> Clearing & warming production cache as www-data…"
	sudo -u www-data env APP_ENV=prod php bin/console cache:clear --no-debug
	sudo -u www-data env APP_ENV=prod php bin/console cache:warmup --no-debug

	@echo "==> Updated."
