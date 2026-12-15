#!/bin/bash
set -e
# =====================================================================
# SSL - Let's Encrypt HTTPS for an installed project (Magento 2 or OpenMage)
# Usage:
#   ./ssl.sh --projectDir=shop --host=shop.example.com --sslEmail=you@example.com
#   ./ssl.sh --projectDir=shop --host=shop.example.com --sslEmail=you@example.com --staging   (test CA, untrusted cert)
#   ./ssl.sh --help
# DNS for the host must point at this server and port 80 must be reachable from the internet.
# Gets the certificate (certbot, webroot challenge, auto-renewed by certbot.timer), rewrites the site
# for HTTPS with a redirect from HTTP, and switches Magento 2's base URLs to https.
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
declare -A OVERRIDES=(); STAGING=""
for arg in "$@"; do
  case "$arg" in
    --help|-h) sed -n '4,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --staging) STAGING=staging ;;
    --defaults|--non-interactive|--yes|-y) ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; OVERRIDES["$key"]="${arg#*=}" ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 1 ;;
  esac
done
projectDir="${OVERRIDES[projectDir]:-}"; [ -n "$projectDir" ] || { echo "[ERROR] --projectDir=NAME is required"; exit 1; }
check_project_name "$projectDir"
webRoot="/var/www/html/$projectDir"; [ -d "$webRoot" ] || { echo "[ERROR] $webRoot not found"; exit 1; }
host="${OVERRIDES[host]:-}"; [ -n "$host" ] || { echo "[ERROR] --host=DOMAIN is required (the public name, e.g. shop.example.com)"; exit 1; }
check_host_name "$host"
email="${OVERRIDES[sslEmail]:-}"; [ -n "$email" ] || { echo "[ERROR] --sslEmail=EMAIL is required (Let's Encrypt expiry notices)"; exit 1; }
# Keep the web server and PHP version the site already uses
existing=$(site_existing "$projectDir" | head -1)
if [ -n "$existing" ]; then WEBSERVER=$(site_config_server "$existing"); echo "[INFO] Web server: $WEBSERVER (from $existing)"; else choose_webserver "${OVERRIDES[webServer]:-auto}"; fi
phpVer="${OVERRIDES[php]:-}"
if [ -z "$phpVer" ] && [ -n "$existing" ]; then phpVer=$(grep -oE 'php[0-9]+\.[0-9]+-fpm\.sock' "$existing" | head -1 | grep -oE '[0-9]+\.[0-9]+' || true); fi
[ -n "$phpVer" ] || phpVer=$(php_version)
kind=$(site_kind "$webRoot")
hosts_add "$host"
# 1) HTTP site with the challenge path, 2) certificate, 3) HTTPS site
site_write "$kind" "$projectDir" "$host" "$webRoot" "$phpVer"
ssl_issue "$host" "$email" "$STAGING"
site_write "$kind" "$projectDir" "$host" "$webRoot" "$phpVer"
if [ "$kind" = m2 ] && [ -f "$webRoot/app/etc/env.php" ]; then magento_use_https "$webRoot" "$host";
elif [ "$kind" = om ]; then echo "[INFO] OpenMage: set the secure base URL to https://$host/ in Admin > System > Configuration > Web"; fi
[ -n "$STAGING" ] && echo "[WARN] Staging certificate: browsers will not trust it. Run again without --staging once it works (delete it first: sudo certbot delete --cert-name $host)"
echo "[DONE] https://$host/"
