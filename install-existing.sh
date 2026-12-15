#!/bin/bash
set -e
# =====================================================================
# EXISTING REPO INSTALL - Clone Git repo -> composer install -> setup:upgrade
# Usage:
#   ./install-existing.sh                                    -> interactive
#   ./install-existing.sh --defaults                         -> defaults, no prompts
#   ./install-existing.sh --defaults --projectDir=my-project --repoUrl=https://github.com/your-org/your-repo.git
# Git access (clone/fetch) runs as YOU, so your SSH keys / credential helper work for private
# repos; the checkout itself is owned by www-data.
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      echo "Usage: ./install-existing.sh [options]"
      echo "  --projectDir=NAME --repoUrl=URL --branch=BRANCH --envFile=PATH --dbName=NAME --dbUser=USER --dbPassword=PASS --skipComposer --skipDbCreate --skipVhost --webServer=apache|nginx|auto"
      echo "  --production   Redis + RabbitMQ (written to env.php with setup:config:set), production mode, cron,"
      echo "                 indexers on schedule, PHP OPcache settings, pre-production check (Magento 2 repos only)"
      echo "  --cacheServer=redis|valkey|none --rabbitmq=true|false and the --redis*/--amqp* flags: see ./install-magento2.sh --help"
      echo "  --ssl=true|false --sslEmail=EMAIL [--sslStaging]   HTTPS with Let's Encrypt (public --host pointing here)"
      exit 0 ;;
    --production) OVERRIDES[production]="true" ;;
    --sslStaging) OVERRIDES[sslStaging]="true" ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    --skipComposer|--skipDbCreate|--skipVhost) OVERRIDES["${arg#--}"]="true" ;;
    *) echo "Unknown arg: $arg"; exit 1 ;;
  esac
done
get_val() {
  local varname="$1" default="$2" prompt="$3" is_secret="${4:-false}"
  [[ "$varname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Invalid variable name: $varname" >&2; exit 2; }
  if [ -n "${OVERRIDES[$varname]+x}" ]; then printf -v "$varname" '%s' "${OVERRIDES[$varname]}"; if [ "$is_secret" = "secret" ]; then echo "[ARG] $varname = ***"; else echo "[ARG] $varname = ${OVERRIDES[$varname]}"; fi; return; fi
  if [ "$NON_INTERACTIVE" = true ]; then printf -v "$varname" '%s' "$default"; if [ "$is_secret" = "secret" ]; then echo "[DEFAULT] $varname = ***"; else echo "[DEFAULT] $varname = $default"; fi; return; fi
  local input=""
  if [ "$is_secret" = "secret" ]; then read -s -p "$prompt [$default]: " input; echo ""; else read -p "$prompt [$default]: " input; fi
  if [ -z "$input" ]; then input="$default"; fi
  printf -v "$varname" '%s' "$input"
}
get_yn() {
  local varname="$1" default="$2" prompt="$3"
  [[ "$varname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Invalid variable name: $varname" >&2; exit 2; }
  if [ -n "${OVERRIDES[$varname]+x}" ]; then local v="${OVERRIDES[$varname]}"; case "$v" in y|Y|yes|YES|true|TRUE|1) v="true" ;; *) v="false" ;; esac; printf -v "$varname" '%s' "$v"; echo "[ARG] $varname = $v"; return; fi
  if [ "$NON_INTERACTIVE" = true ]; then local d; case "$default" in y|Y|yes|YES|true|TRUE|1) d="true" ;; *) d="false" ;; esac; printf -v "$varname" '%s' "$d"; echo "[DEFAULT] $varname = $d"; return; fi
  local input=""; read -p "$prompt (y/n) [$default]: " input; if [ -z "$input" ]; then input="$default"; fi
  case "$input" in y|Y|yes|YES|true|TRUE) input="true" ;; *) input="false" ;; esac; printf -v "$varname" '%s' "$input"
}
echo "=========================================="; echo "  EXISTING REPO INSTALL"; echo "=========================================="
get_val "projectDir" "my-project" "Project directory name"
check_project_name "$projectDir"
get_val "repoUrl" "https://github.com/your-org/your-repo.git" "Git repo URL"
get_val "branch" "main" "Git branch (will fallback to master if main missing)"
if [ -n "${OVERRIDES[host]}" ]; then host="${OVERRIDES[host]}";
elif [ "$NON_INTERACTIVE" = true ]; then host="$projectDir.magento.com.local";
else read -p "Site host (blank = $projectDir.magento.com.local): " hostInput; if [ -z "$hostInput" ]; then host="$projectDir.magento.com.local"; else host="$hostInput"; fi; fi
check_host_name "$host"
baseUrl="http://$host/"
get_val "dbHost" "localhost" "DB Host"
if [ -n "${OVERRIDES[dbName]+x}" ]; then dbName="${OVERRIDES[dbName]}";
elif [ "$NON_INTERACTIVE" = true ]; then dbName="$projectDir";
else read -p "DB Name [$projectDir]: " inputDbName; if [ -z "$inputDbName" ]; then dbName="$projectDir"; else dbName="$inputDbName"; fi; fi
check_db_name "$dbName"
get_val "dbUser" "root" "DB User"
get_val "dbPassword" "Magento_2" "DB Password" "secret"
get_val "envFile" "bk/env.php" "Path to env.php to copy (relative to script dir, blank to skip)"
get_yn "skipComposer" "n" "Skip composer install?"
get_yn "skipDbCreate" "n" "Skip DB create?"
get_yn "skipVhost" "n" "Skip vhost/hosts setup?"
get_yn "production" "n" "Production install? (Redis, RabbitMQ, production mode, cron)"
services_read_options
get_yn "ssl" "n" "HTTPS with Let's Encrypt? (needs a public domain pointing at this server)"
if [ "$ssl" = true ]; then
  [ "$skipVhost" = false ] || { echo "[ERROR] --ssl needs the site config: drop --skipVhost"; exit 1; }
  get_val "sslEmail" "" "Email for Let's Encrypt expiry notices"
  ssl_validate "$host" "$sslEmail" || exit 1
fi
webRoot=/var/www/html/$projectDir
echo ""; echo "=========================================="; echo "Project : $projectDir -> $webRoot"; echo "Repo    : $repoUrl (branch: $branch)"; echo "Host    : $host -> $baseUrl"; echo "DB      : $dbName @ $dbHost"; echo "EnvFile : $envFile"; echo "Production: $production | HTTPS: $ssl"; services_summary; echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; fi
# --- Existing folder that is NOT a git checkout: never delete silently (no backup would be made) ---
if [ -d "$webRoot" ] && [ ! -d "$webRoot/.git" ] && [ "$NON_INTERACTIVE" = true ]; then
  echo "[ERROR] $webRoot exists but is not a git checkout. Not deleting it without a backup."
  echo "        Use: ./install.sh --reinstall --platform=existing --projectDir=$projectDir   (backs up first)"
  echo "        or:  ./uninstall.sh --projectDir=$projectDir   then run this again"
  exit 1
fi
echo "=== Checking system requirements ==="
command_exists() { command -v "$1" >/dev/null 2>&1; }
php_ext_loaded() { php -m | grep -qi "^$1$"; }
choose_webserver "${OVERRIDES[webServer]:-auto}"
if [ "$skipVhost" = false ]; then check_webserver_conflict; fi
sudo apt-get update -y
PHP_WANTED="8.3"
# Keep the PHP already installed (the repo decides which version it needs); extension packages must match it
if command_exists php; then PHP_VER=$(php_version); echo "[SKIP] php found: $PHP_VER"; PHP_WANTED="$PHP_VER";
else echo "[INSTALL] php $PHP_WANTED"; php_install_and_switch "$PHP_WANTED"; fi
declare -A PHP_EXTS=(
  [bcmath]="php$PHP_WANTED-bcmath" [curl]="php$PHP_WANTED-curl" [gd]="php$PHP_WANTED-gd"
  [intl]="php$PHP_WANTED-intl" [mbstring]="php$PHP_WANTED-mbstring" [pdo_mysql]="php$PHP_WANTED-mysql"
  [soap]="php$PHP_WANTED-soap" [xsl]="php$PHP_WANTED-xsl" [zip]="php$PHP_WANTED-zip"
  [dom]="php$PHP_WANTED-xml" [simplexml]="php$PHP_WANTED-xml" [openssl]="php$PHP_WANTED-common"
)
for ext in "${!PHP_EXTS[@]}"; do pkg="${PHP_EXTS[$ext]}"; if php_ext_loaded "$ext"; then echo "[SKIP] php-$ext already installed"; else echo "[INSTALL] php-$ext missing - installing $pkg..."; sudo apt-get install -y "$pkg"; fi; done
if command_exists composer; then echo "[SKIP] composer: $(composer --version | head -1)";
else sudo apt-get install -y curl; php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"; php composer-setup.php --install-dir=/usr/local/bin --filename=composer; rm composer-setup.php; fi
if [ "$skipVhost" = false ]; then webserver_setup "$PHP_WANTED"; fi
if command_exists mysql; then echo "[SKIP] mysql"; else sudo apt-get install -y mysql-server; fi
sudo systemctl enable mysql; sudo systemctl start mysql || true
for tool in git unzip zip; do if command_exists $tool; then echo "[SKIP] $tool"; else sudo apt-get install -y $tool; fi; done
services_setup
if [ "$skipVhost" = false ]; then
  hosts_add "$host"
else echo "[SKIP] vhost/hosts setup"; fi
if [ "$skipDbCreate" = false ]; then mysql_login "$dbUser" "$dbPassword" "$dbHost"; db_sql -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`"; echo "[OK] Database $dbName ready (NOT dropped - existing data kept)"; else echo "[SKIP] DB create"; fi
# --- Git: network access as the current user; checkout owned by www-data ---
if [ "$NON_INTERACTIVE" = true ]; then export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes"; fi
remote_has_branch() { git ls-remote --exit-code --heads "$repoUrl" "refs/heads/$1" >/dev/null 2>&1; }
www_git() { sudo -u www-data git -C "$webRoot" "$@"; }
if remote_has_branch "$branch"; then useBranch="$branch"
elif remote_has_branch master; then echo "[WARN] Branch '$branch' not found - using master"; useBranch=master
elif remote_has_branch main; then echo "[WARN] Branch '$branch' not found - using main"; useBranch=main
else
  echo "[ERROR] Cannot read branch '$branch' (or master/main) from $repoUrl"
  echo "        Check the URL and that 'git ls-remote $repoUrl' works for $(id -un) (SSH key / token)."
  exit 1
fi
GIT_TMP=$(mktemp -d)
if [ -d "$webRoot/.git" ]; then
  echo "[INFO] $webRoot already has .git - updating to origin/$useBranch"
  # Public repos: www-data can fetch directly. Private: fetch as you into a temp bare copy, then www-data fetches from it.
  if ! sudo -u www-data env GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" git -C "$webRoot" fetch origin "+refs/heads/$useBranch:refs/remotes/origin/$useBranch" 2>/dev/null; then
    echo "[INFO] www-data cannot fetch $repoUrl (private repo?) - fetching as $(id -un)"
    git clone --quiet --bare --single-branch --branch "$useBranch" "$repoUrl" "$GIT_TMP/src.git"
    sudo chown -R www-data:www-data "$GIT_TMP"
    www_git fetch "$GIT_TMP/src.git" "+refs/heads/$useBranch:refs/remotes/origin/$useBranch"
  fi
  www_git checkout "$useBranch" 2>/dev/null || www_git checkout -b "$useBranch" "origin/$useBranch"
  www_git merge --ff-only "origin/$useBranch" || { echo "[ERROR] Local branch has diverged from origin/$useBranch (local commits or changes) - resolve by hand in $webRoot"; sudo rm -rf "$GIT_TMP"; exit 1; }
else
  if [ -d "$webRoot" ]; then
    read -p "WARNING: $webRoot exists but no .git. DELETE WITHOUT BACKUP? (y/n) [n]: " delConfirm; delConfirm=${delConfirm:-n}; [[ "$delConfirm" =~ ^[Yy]$ ]] && sudo rm -rf "$webRoot" || { echo "Aborted. Tip: ./uninstall.sh --projectDir=$projectDir makes a backup first."; exit 1; }
  fi
  echo "[CLONE] $repoUrl -> $webRoot (branch: $useBranch, as $(id -un))"
  git clone --branch "$useBranch" "$repoUrl" "$GIT_TMP/repo"
  sudo mv "$GIT_TMP/repo" "$webRoot"
  sudo chown -R www-data:www-data "$webRoot"
fi
sudo rm -rf "$GIT_TMP"
cd "$webRoot"
sudo -u www-data git config core.fileMode false
if [ -f "$SCRIPT_DIR/run.sh" ]; then sudo cp "$SCRIPT_DIR/run.sh" "$webRoot/run.sh"; echo "[OK] Copied run.sh from $SCRIPT_DIR";
elif [ -f ./run.sh ]; then echo "[SKIP] run.sh already in project";
else
  echo "[CREATE] run.sh not found - creating default"
  if [ "$production" = true ]; then write_run_sh "$webRoot" production; else write_run_sh "$webRoot" developer; fi
fi
sudo chmod +x run.sh; sudo chown www-data:www-data run.sh
if [ -n "$envFile" ] && [ "$envFile" != "skip" ] && [ "$envFile" != "none" ]; then
  if [ -f "$SCRIPT_DIR/$envFile" ]; then sudo mkdir -p app/etc; sudo cp "$SCRIPT_DIR/$envFile" app/etc/env.php; echo "[OK] Copied env.php from $SCRIPT_DIR/$envFile";
  elif [ -f "$envFile" ]; then sudo cp "$envFile" app/etc/env.php; echo "[OK] Copied env.php from $envFile";
  elif [ -f app/etc/env.php ]; then echo "[SKIP] app/etc/env.php already exists in repo - keeping it";
  else echo "[WARN] env.php not found at $SCRIPT_DIR/$envFile and not in repo"; echo "       Project will need manual env.php or setup:install"; fi
else echo "[SKIP] env.php copy skipped"; fi
# Composer runs as www-data: give it its own COMPOSER_HOME holding the repo.magento.com keys
# (kept out of the git checkout so auth.json can't be committed by accident)
COMPOSER_HOME_DIR=/var/www/.config/composer
sudo install -d -o www-data -g www-data -m 700 "$COMPOSER_HOME_DIR" "$COMPOSER_HOME_DIR/cache"
if [ -f "$SCRIPT_DIR/auth.json" ]; then sudo install -o www-data -g www-data -m 600 "$SCRIPT_DIR/auth.json" "$COMPOSER_HOME_DIR/auth.json"; echo "[OK] auth.json installed for www-data composer";
elif ! sudo test -f "$COMPOSER_HOME_DIR/auth.json" && [ ! -f auth.json ]; then echo "[WARN] No auth.json in $SCRIPT_DIR - composer install fails if the repo needs repo.magento.com packages"; fi
sudo chown -R www-data:www-data .
sudo find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w {} + 2>/dev/null || true
sudo find var generated vendor pub/static pub/media app/etc -type d -exec chmod g+ws {} + 2>/dev/null || true
sudo chmod u+x bin/magento 2>/dev/null || true
if [ "$skipComposer" = false ]; then echo "[INFO] Running composer install (this takes a while)..."; COMPOSER_BIN="$(command -v composer)"; sudo -u www-data env COMPOSER_HOME="$COMPOSER_HOME_DIR" COMPOSER_CACHE_DIR="$COMPOSER_HOME_DIR/cache" php -d xdebug.mode=off "$COMPOSER_BIN" install --no-interaction --optimize-autoloader; else echo "[SKIP] composer install"; fi
# Site config after clone + composer: Magento 2 vs OpenMage is decided from the files, and
# the Nginx Magento 2 site needs nginx.conf.sample (from the repo, or from vendor/magento/magento2-base)
if [ "$skipVhost" = false ]; then site_write "$(site_kind "$webRoot")" "$projectDir" "$host" "$webRoot" "$PHP_WANTED"; fi
if [ "$ssl" = true ]; then
  ssl_issue "$host" "$sslEmail" "$([ "${OVERRIDES[sslStaging]}" = true ] && echo staging)"
  site_write "$(site_kind "$webRoot")" "$projectDir" "$host" "$webRoot" "$PHP_WANTED"   # now with HTTPS
fi
# Redis / RabbitMQ go into env.php before setup:upgrade, which then creates the RabbitMQ queues
if [ "$cacheServer" != none ] || [ "$rabbitmq" = true ]; then
  if [ ! -f bin/magento ]; then echo "[WARN] Not a Magento 2 project - Redis/RabbitMQ settings skipped (configure app/etc/local.xml by hand for OpenMage)";
  elif [ ! -f app/etc/env.php ]; then echo "[WARN] No app/etc/env.php - Redis/RabbitMQ not configured. After creating it: ./services.sh --projectDir=$projectDir";
  else magento_services_args; sudo -u www-data php bin/magento setup:config:set --no-interaction "${SVC_ARGS[@]}"; echo "[OK] Redis/RabbitMQ settings written to app/etc/env.php"; fi
fi
if [ "$production" = true ] && [ -f bin/magento ]; then
  sudo -u www-data php bin/magento setup:upgrade
  php_production_ini "$PHP_WANTED"
  [ "$skipVhost" = true ] || webserver_harden
  magento_go_production "$webRoot"
else
  echo "[INFO] Running ./run.sh (setup:upgrade + di:compile + static deploy)..."; bash ./run.sh   # run.sh calls "sudo -u www-data" itself - running it AS www-data fails (www-data has no sudo)
  sudo -u www-data php bin/magento deploy:mode:set developer 2>/dev/null || true
  sudo -u www-data php bin/magento cache:clean; sudo -u www-data php bin/magento cache:flush
fi
if [ "$ssl" = true ] && [ -f bin/magento ]; then magento_use_https "$webRoot" "$host" || echo "[WARN] Could not switch the base URLs to https - bin/magento setup:store-config:set --base-url=https://$host/ --base-url-secure=https://$host/ --use-secure=1 --use-secure-admin=1"; baseUrl="https://$host/"; fi
echo ""; echo "=========================================="; echo "DONE - EXISTING REPO!"; echo "Store: $baseUrl"; echo "Admin: ${baseUrl}admin"; echo "Rebuild: cd $webRoot && ./run.sh"; echo "Update:  cd $webRoot && git pull && composer install && ./run.sh"; echo "=========================================="
if [ "$production" = true ] && [ -f bin/magento ]; then
  if [ "$rabbitmq" = true ] && [ -z "${OVERRIDES[amqpPassword]}" ]; then echo "[INFO] RabbitMQ password for $amqpUser was generated - it is in $webRoot/app/etc/env.php"; fi
  echo ""; echo "=== Pre-production check ==="
  "$SCRIPT_DIR/preprod-check.sh" --projectDir="$projectDir" || echo "[WARN] Fix the FAIL items above before going live (re-check: ./preprod-check.sh --projectDir=$projectDir)"
fi
