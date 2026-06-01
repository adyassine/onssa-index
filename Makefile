# ============================================================================
#  ONSSA index — EC2 deployment
#
#  Target host: Ubuntu 22.04/24.04 EC2 instance (PHP 8.4 + nginx + php-fpm).
#  No database required at runtime — the app reads data/products.json.
#
#  Quick start:
#     make provision EC2_HOST=1.2.3.4 SSH_KEY=~/.ssh/onssa.pem   # once, on a fresh box
#     make deploy    EC2_HOST=1.2.3.4 SSH_KEY=~/.ssh/onssa.pem   # every release
#
#  Override any variable on the command line, e.g. EC2_USER=admin PHP_VERSION=8.4
# ============================================================================

# ---- Configuration (override on the CLI) ----------------------------------
EC2_HOST     ?=
EC2_USER     ?= ubuntu
SSH_KEY      ?= ~/.ssh/id_rsa
DEPLOY_PATH  ?= /var/www/onssa-index
PHP_VERSION  ?= 8.4
DOMAIN       ?= _
APP_SECRET   ?=

PHP_SOCK     := /run/php/php$(PHP_VERSION)-fpm.sock
SSH          := ssh -i $(SSH_KEY) -o StrictHostKeyChecking=accept-new $(EC2_USER)@$(EC2_HOST)
RSYNC_EXCLUDE := --exclude='.git' --exclude='var' --exclude='vendor' \
                 --exclude='.env.local' --exclude='.env.*.local' \
                 --exclude='node_modules' --exclude='public/assets' \
                 --exclude='tests' --exclude='*.xls' --exclude='*.xls.gz'

.DEFAULT_GOAL := help

# ---- Helpers ---------------------------------------------------------------
.PHONY: help
help: ## Show this help
	@echo "ONSSA index — deployment targets:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "Required: EC2_HOST=<ip/dns>  SSH_KEY=<path to .pem>"

.PHONY: guard
guard:
	@test -n "$(EC2_HOST)" || { echo "ERROR: set EC2_HOST=<ip or dns> (and SSH_KEY=<path>)"; exit 1; }

.PHONY: ssh
ssh: guard ## Open an interactive SSH session on the instance
	@$(SSH)

# ---- One-time provisioning -------------------------------------------------
.PHONY: provision
provision: guard ## Install PHP, nginx, composer & configure the host (run once)
	@echo "==> Installing system packages on $(EC2_HOST)…"
	$(SSH) 'set -e; \
		sudo apt-get update -qq; \
		sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq software-properties-common ca-certificates curl unzip rsync git acl; \
		sudo add-apt-repository -y ppa:ondrej/php; \
		sudo add-apt-repository -y ppa:ondrej/nginx; \
		sudo apt-get update -qq; \
		sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx \
			php$(PHP_VERSION)-fpm php$(PHP_VERSION)-cli php$(PHP_VERSION)-ctype \
			php$(PHP_VERSION)-iconv php$(PHP_VERSION)-mbstring php$(PHP_VERSION)-intl \
			php$(PHP_VERSION)-xml php$(PHP_VERSION)-opcache; \
		command -v composer >/dev/null 2>&1 || { \
			curl -sS https://getcomposer.org/installer | sudo php -- --install-dir=/usr/local/bin --filename=composer; }; \
		sudo mkdir -p $(DEPLOY_PATH); \
		sudo chown -R $(EC2_USER):www-data $(DEPLOY_PATH); \
		echo "OK: provisioned PHP $(PHP_VERSION), nginx, composer."'
	@$(MAKE) nginx
	@echo "==> Provisioning complete."

# ---- Web server config -----------------------------------------------------
.PHONY: nginx
nginx: guard ## Upload & enable the nginx site, then reload nginx
	@echo "==> Installing nginx site config…"
	sed -e 's|__DOMAIN__|$(DOMAIN)|g' \
	    -e 's|__ROOT__|$(DEPLOY_PATH)|g' \
	    -e 's|__PHP_SOCK__|$(PHP_SOCK)|g' \
	    deploy/nginx.conf | $(SSH) 'cat | sudo tee /etc/nginx/sites-available/onssa.conf >/dev/null'
	$(SSH) 'set -e; \
		sudo ln -sf /etc/nginx/sites-available/onssa.conf /etc/nginx/sites-enabled/onssa.conf; \
		sudo rm -f /etc/nginx/sites-enabled/default; \
		sudo nginx -t; \
		sudo systemctl reload nginx; \
		echo "OK: nginx configured."'

# ---- Deploy a release ------------------------------------------------------
.PHONY: deploy
deploy: guard sync install env build restart ## Full release: sync + composer + build + restart
	@echo "==> Deployed to http://$(EC2_HOST)/"

.PHONY: sync
sync: guard ## Rsync the codebase to the instance
	@echo "==> Syncing code to $(DEPLOY_PATH)…"
	rsync -az --delete $(RSYNC_EXCLUDE) -e "ssh -i $(SSH_KEY) -o StrictHostKeyChecking=accept-new" \
		./ $(EC2_USER)@$(EC2_HOST):$(DEPLOY_PATH)/

.PHONY: install
install: guard ## composer install --no-dev on the instance
	@echo "==> Installing PHP dependencies…"
	$(SSH) 'cd $(DEPLOY_PATH) && composer install --no-dev --optimize-autoloader --no-interaction --prefer-dist'

.PHONY: env
env: guard ## Ensure a production .env.local (APP_ENV=prod + APP_SECRET) exists
	@echo "==> Ensuring production environment…"
	$(SSH) 'set -e; cd $(DEPLOY_PATH); \
		if [ ! -f .env.local ]; then \
			secret="$(APP_SECRET)"; \
			[ -n "$$secret" ] || secret=$$(openssl rand -hex 16); \
			printf "APP_ENV=prod\nAPP_DEBUG=0\nAPP_SECRET=%s\n" "$$secret" > .env.local; \
			echo "OK: created .env.local"; \
		else echo "OK: .env.local already present"; fi'

.PHONY: build
build: guard ## Warm cache & compile assets for prod
	@echo "==> Building (assets + prod cache)…"
	$(SSH) 'set -e; cd $(DEPLOY_PATH); \
		php bin/console importmap:install; \
		php bin/console asset-map:compile; \
		APP_ENV=prod php bin/console cache:clear --no-debug; \
		APP_ENV=prod php bin/console cache:warmup --no-debug; \
		sudo chown -R www-data:www-data var; \
		sudo find var -type d -exec chmod 775 {} \; ; \
		echo "OK: build complete."'

.PHONY: restart
restart: guard ## Restart php-fpm and reload nginx
	@echo "==> Restarting services…"
	$(SSH) 'sudo systemctl restart php$(PHP_VERSION)-fpm && sudo systemctl reload nginx && echo "OK: services restarted."'

# ---- Operations ------------------------------------------------------------
.PHONY: status
status: guard ## Show service status on the instance
	$(SSH) 'systemctl --no-pager status php$(PHP_VERSION)-fpm nginx | sed -n "1,12p"'

.PHONY: logs
logs: guard ## Tail the application and nginx error logs
	$(SSH) 'sudo tail -n 60 -f $(DEPLOY_PATH)/var/log/prod.log /var/log/nginx/onssa_error.log'
