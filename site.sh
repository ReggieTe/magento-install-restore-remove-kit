#!/bin/bash
set -e
# =====================================================================
# site.sh - (Re)write the web server site config for ONE existing project
# Usage:
#   ./site.sh --projectDir=my-project                      -> rewrite with the current PHP
#   ./site.sh --projectDir=my-project --php=8.2            -> this site only on PHP 8.2 (Nginx / PHP-FPM)
#   ./site.sh --projectDir=my-project --webServer=nginx --host=shop.local
# Use it after upgrading Magento (new nginx.conf.sample) or to give one site its own PHP version.
# With Apache (mod_php) the PHP version is shared by every site, so --php must match it.
# Note: bin/magento / cron use the CLI PHP; run them as "php8.2 bin/magento ..." for a site on another version.
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --help|-h) sed -n '4,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; OVERRIDES["$key"]="${arg#*=}" ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 1 ;;
  esac
done
projectDir="${OVERRIDES[projectDir]:-}"
[ -n "$projectDir" ] || { echo "[ERROR] --projectDir=NAME is required"; exit 1; }
check_project_name "$projectDir"
host="${OVERRIDES[host]:-$projectDir.magento.com.local}"; check_host_name "$host"
webRoot="/var/www/html/$projectDir"
[ -d "$webRoot" ] || { echo "[ERROR] $webRoot not found"; exit 1; }
phpVer="${OVERRIDES[php]:-$(php_version)}"
[[ "$phpVer" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "[ERROR] --php must look like 8.2 (got '$phpVer')"; exit 1; }
choose_webserver "${OVERRIDES[webServer]:-auto}"
check_webserver_conflict
kind=$(site_kind "$webRoot")
echo "Project: $projectDir ($kind) | Host: $host | Web server: $WEBSERVER | PHP: $phpVer"
if [ "$WEBSERVER" = apache ]; then
  enabled=$(ls /etc/apache2/mods-enabled/php*.load 2>/dev/null | sed -E 's#.*/php([0-9.]+)\.load#\1#' | head -n 1)
  if [ -n "$enabled" ] && [ "$enabled" != "$phpVer" ]; then
    echo "[ERROR] Apache runs PHP $enabled for ALL sites (mod_php); a per-site PHP version needs Nginx (--webServer=nginx)."
    exit 1
  fi
else
  # PHP-FPM + the extensions Magento needs, for this version
  if ! dpkg -s "php$phpVer-fpm" >/dev/null 2>&1; then
    if ! apt-cache show "php$phpVer-fpm" >/dev/null 2>&1; then sudo apt-get install -y software-properties-common; sudo add-apt-repository -y ppa:ondrej/php; sudo apt-get update -y; fi
  fi
  pkgs=()
  for e in fpm bcmath curl gd intl mbstring mysql soap xml xsl zip; do dpkg -s "php$phpVer-$e" >/dev/null 2>&1 || pkgs+=("php$phpVer-$e"); done
  if [ ${#pkgs[@]} -gt 0 ]; then echo "[INSTALL] ${pkgs[*]}"; sudo apt-get install -y "${pkgs[@]}"; fi
  sudo systemctl enable "php$phpVer-fpm"; sudo systemctl start "php$phpVer-fpm"
fi
webserver_setup "$phpVer"
site_write "$kind" "$projectDir" "$host" "$webRoot" "$phpVer"
hosts_add "$host"
echo "[DONE] http://$host/ served by $WEBSERVER with PHP $phpVer"
