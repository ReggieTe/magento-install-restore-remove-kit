#!/bin/bash
set -e
# =====================================================================
# SERVICES - add Redis/Valkey + RabbitMQ to an EXISTING Magento 2 project, optionally switch it to production
# Usage:
#   ./services.sh --projectDir=shop                         -> Redis + RabbitMQ (asks first)
#   ./services.sh --defaults --projectDir=shop --cacheServer=valkey --rabbitmq=false
#   ./services.sh --defaults --projectDir=shop --production -> + production mode, cron, indexers, PHP OPcache
#   ./services.sh --help
# Writes the settings into app/etc/env.php with bin/magento setup:config:set, then runs setup:upgrade
# (which creates the RabbitMQ queues). Run ./preprod-check.sh --projectDir=shop afterwards.
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      sed -n '4,10p' "$0" | sed 's/^# \{0,1\}//'
      echo ""
      echo "Options:"
      echo "  --projectDir=NAME                     Magento 2 project in /var/www/html (required)"
      echo "  --cacheServer=redis|valkey|none       cache + full-page cache + sessions (default redis)"
      echo "  --redisHost=HOST --redisPort=PORT --redisPassword=PASS   (default 127.0.0.1:6379, no password)"
      echo "  --redisCacheDb=N --redisPageDb=N --redisSessionDb=N      (default 0 / 1 / 2 - give each project its own)"
      echo "  --redisSessionPort=PORT --redisSessionHost=HOST          sessions server (local Redis: own instance on 6380)"
      echo "  --redisMaxMemory=SIZE                 cache instance memory when the kit installs Redis (default RAM/4, e.g. 2gb)"
      echo "  --rabbitmq=true|false                 message queues on RabbitMQ (default true)"
      echo "  --amqpHost=HOST --amqpPort=PORT --amqpVhost=NAME --amqpUser=USER --amqpPassword=PASS"
      echo "                                        (default localhost:5672, vhost + user = projectDir; password: kept from env.php, else random)"
      echo "  --production                          also: PHP production settings, web server version hidden, production mode,"
      echo "                                        indexers on schedule, cron"
      echo "  --defaults                            no prompts"
      exit 0 ;;
    --production) OVERRIDES[production]="true" ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 1 ;;
  esac
done
get_val() {
  local varname="$1" default="$2" prompt="$3"
  [[ "$varname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Invalid variable name: $varname" >&2; exit 2; }
  if [ -n "${OVERRIDES[$varname]+x}" ]; then printf -v "$varname" '%s' "${OVERRIDES[$varname]}"; echo "[ARG] $varname = ${OVERRIDES[$varname]}"; return; fi
  if [ "$NON_INTERACTIVE" = true ]; then printf -v "$varname" '%s' "$default"; echo "[DEFAULT] $varname = $default"; return; fi
  local input=""; read -p "$prompt [$default]: " input; printf -v "$varname" '%s' "${input:-$default}"
}
get_yn() {
  local varname="$1" default="$2" prompt="$3" v
  [[ "$varname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Invalid variable name: $varname" >&2; exit 2; }
  if [ -n "${OVERRIDES[$varname]+x}" ]; then v="${OVERRIDES[$varname]}"; echo "[ARG] $varname = $v";
  elif [ "$NON_INTERACTIVE" = true ]; then v="$default"; else read -p "$prompt (y/n) [$default]: " v; v="${v:-$default}"; fi
  case "$v" in y|Y|yes|YES|true|TRUE|1) v="true" ;; *) v="false" ;; esac; printf -v "$varname" '%s' "$v"
}
echo "=========================================="; echo "  REDIS / RABBITMQ / PRODUCTION SETUP"; echo "=========================================="
if [ -z "${OVERRIDES[projectDir]}" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] --projectDir=NAME is required"; exit 1; fi
  read -p "Project directory: " projectDir
else projectDir="${OVERRIDES[projectDir]}"; fi
check_project_name "$projectDir"
webRoot=/var/www/html/$projectDir
[ -f "$webRoot/bin/magento" ] || { echo "[ERROR] $webRoot is not a Magento 2 project (no bin/magento). OpenMage: configure Redis in app/etc/local.xml by hand."; exit 1; }
[ -f "$webRoot/app/etc/env.php" ] || { echo "[ERROR] $webRoot/app/etc/env.php missing - install the project first"; exit 1; }
get_yn "production" "n" "Also switch to production (mode, cron, indexers, PHP settings)?"
services_read_options on
echo ""; echo "Project      : $webRoot"; services_summary; echo "Production   : $production"
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " c; [[ "${c:-y}" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; fi
PHP_WANTED=$(php_version)
sudo apt-get update -y
services_setup
cd "$webRoot"
magento_services_args
if [ ${#SVC_ARGS[@]} -gt 0 ]; then
  sudo -u www-data php bin/magento setup:config:set --no-interaction "${SVC_ARGS[@]}"; echo "[OK] Settings written to app/etc/env.php"
fi
if [ "$production" = true ]; then
  # Store is offline from here until compile + static deploy are done; a failure leaves it in maintenance mode
  trap 'echo "[ERROR] Failed - store left in maintenance mode. Fix it, re-run, or: sudo -u www-data php bin/magento maintenance:disable"' ERR
  sudo -u www-data php bin/magento maintenance:enable
  sudo -u www-data php bin/magento setup:upgrade   # clears generated code; deploy:mode:set production recompiles it
  php_production_ini "$PHP_WANTED"
  siteConf=$(site_existing "$projectDir" | head -1)
  if [ -n "$siteConf" ]; then WEBSERVER=$(site_config_server "$siteConf"); webserver_harden; else echo "[SKIP] No site config for $projectDir - web server not hardened"; fi
  magento_go_production "$webRoot"
  sudo -u www-data php bin/magento maintenance:disable
else
  # --keep-generated: don't throw away compiled code (needed in production mode, harmless in developer mode)
  sudo -u www-data php bin/magento setup:upgrade --keep-generated
  sudo -u www-data php bin/magento cache:flush
fi
echo ""; echo "=========================================="; echo "DONE: $projectDir"; services_summary
if [ "$rabbitmq" = true ] && [ -z "${OVERRIDES[amqpPassword]}" ]; then echo "RabbitMQ password: in $webRoot/app/etc/env.php"; fi
echo "Check it: ./preprod-check.sh --projectDir=$projectDir"; echo "=========================================="
