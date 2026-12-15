#!/bin/bash
set -e
set -o pipefail
# =====================================================================
# UNINSTALL - Backup first, then delete
# Backup creates BOTH: files.tar.gz + files.zip + db.sql.gz + db.zip
#   .tar.gz = Linux, keeps permissions/symlinks (best for Linux->Linux)
#   .zip    = Windows / portable (double-click, Drive, email)
# If files.tar.gz or db.sql.gz cannot be created, NOTHING is deleted.
# Default backup dir: ~/magento-backups (not /tmp, which is wiped on reboot)
# Usage:
#   ./uninstall.sh --projectDir=my-project
#   ./uninstall.sh --defaults --projectDir=my-project
#   ./uninstall.sh --projectDir=my-project --keepDb
#   ./uninstall.sh --projectDir=my-project --noBackup
#   ./uninstall.sh --projectDir=my-project --backupDir=/home/user/backups
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      echo "Usage: ./uninstall.sh --projectDir=NAME [options]"
      echo "  --host=HOST --dbName=NAME --dbUser=USER --dbPassword=PASS --dbHost=HOST"
      echo "  --keepDb --keepFiles --keepVhost --keepHosts --backupDir=PATH --noBackup --defaults"
      echo "  --removeCert   also delete the Let's Encrypt certificate for the host (kept by default, so a restore keeps HTTPS)"
      echo "Backup: files.tar.gz + files.zip + db.sql.gz + db.zip + vhost.conf + env.php + crontab.txt + RESTORE.txt"
      echo "Also removes the project's Magento cron (www-data crontab) and, unless --keepDb, its local RabbitMQ vhost + user."
      exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    --keepDb|--keepFiles|--keepVhost|--keepHosts|--noBackup|--skipBackup|--backup|--removeCert) OVERRIDES["${arg#--}"]="true" ;;
    *) echo "Unknown arg: $arg"; exit 1 ;;
  esac
done
get_override() {
  local key="$1" default="$2"
  if [ -n "${OVERRIDES[$key]+x}" ]; then echo "${OVERRIDES[$key]}"; else echo "$default"; fi
}
projectDir=$(get_override "projectDir" "")
if [ -z "$projectDir" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] --uninstall needs --projectDir=NAME"; echo "Example: ./uninstall.sh --projectDir=my-project"; exit 1; fi
  read -p "Project directory to uninstall [my-project]: " projectDir; projectDir=${projectDir:-my-project}
fi
check_project_name "$projectDir"
host=$(get_override "host" ""); [ -n "$host" ] || host="$projectDir.magento.com.local"
check_host_name "$host"
dbName=$(get_override "dbName" ""); [ -n "$dbName" ] || dbName="$projectDir"
check_db_name "$dbName"
dbUser=$(get_override "dbUser" "root")
# MAGENTOKIT_DB_PASSWORD lets other scripts (restore.sh) pass the password without putting it on the command line
dbPassword=$(get_override "dbPassword" "${MAGENTOKIT_DB_PASSWORD:-Magento_2}")
dbHost=$(get_override "dbHost" "localhost")
mysql_login "$dbUser" "$dbPassword" "$dbHost"
keepDb=$(get_override "keepDb" "false")
keepFiles=$(get_override "keepFiles" "false")
keepVhost=$(get_override "keepVhost" "false")
keepHosts=$(get_override "keepHosts" "false")
backupDir=$(get_override "backupDir" "$HOME/magento-backups")
backupDir="${backupDir/#\~/$HOME}"
if [ -z "$backupDir" ]; then backupDir="$HOME/magento-backups"; fi
doBackup="true"
if [ -n "${OVERRIDES[noBackup]+x}" ] || [ -n "${OVERRIDES[skipBackup]+x}" ]; then doBackup="false"; fi
if [ "$(get_override "backup" "true")" = "false" ]; then doBackup="false"; fi
webRoot=/var/www/html/$projectDir
vhostFile=$(site_existing "$projectDir" | head -n 1)   # Apache or Nginx site config, whichever exists
stamp=$(date +%Y%m%d-%H%M%S)
backupPath="$backupDir/${projectDir}-${stamp}"
echo "=========================================="; echo "  UNINSTALL - BACKUP FIRST, THEN DELETE"; echo "=========================================="
echo "Project Dir : $webRoot $([ "$keepFiles" = "true" ] && echo "[KEPT]")"
echo "Site config : ${vhostFile:-none found} $([ "$keepVhost" = "true" ] && echo "[KEPT]")"
echo "Hosts entry : $host $([ "$keepHosts" = "true" ] && echo "[KEPT]")"
echo "Database    : $dbName $([ "$keepDb" = "true" ] && echo "[KEPT]")"
echo "Backup      : $doBackup $([ "$doBackup" = "true" ] && echo "-> $backupPath")"
echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then
  echo "WARNING: This will backup then delete. Type project name to confirm."
  read -p "Type '$projectDir' to confirm: " confirmName
  if [ "$confirmName" != "$projectDir" ]; then echo "Aborted."; exit 1; fi
else echo "[AUTO] Proceeding without confirmation (--defaults)"; fi
if [ "$doBackup" = "true" ]; then
  echo ""; echo "[BACKUP] Creating backup BEFORE uninstall: $backupPath"
  backup_fail() {
    echo "[ERROR] Backup failed: $1"
    echo "[ABORT] Nothing was deleted. Fix the problem above and run again (partial backup left in $backupPath)."
    exit 1
  }
  # Backup dir is owned by the user running this script, so plain redirects (> file) work
  mkdir -p "$backupPath" 2>/dev/null || { sudo mkdir -p "$backupPath" && sudo chown "$(id -u):$(id -g)" "$backupPath"; } || backup_fail "cannot create $backupPath"
  chmod 700 "$backupPath" || true   # contains env.php + DB dump (credentials, customer data)
  [ -w "$backupPath" ] || backup_fail "$backupPath is not writable"
  # Ensure zip/unzip exist for .zip format
  command -v zip >/dev/null 2>&1 || sudo apt-get install -y zip
  command -v unzip >/dev/null 2>&1 || sudo apt-get install -y unzip
  # --- Files: tar.gz is REQUIRED (restore.sh uses it first), zip is a portable extra ---
  if [ -d "$webRoot" ] && [ "$keepFiles" = "false" ]; then
    echo "[BACKUP] Files: $webRoot -> files.tar.gz + files.zip ..."
    sudo tar -czf "$backupPath/files.tar.gz" --exclude="$projectDir/var/cache" --exclude="$projectDir/var/page_cache" --exclude="$projectDir/var/session" --exclude="$projectDir/generated" --exclude="$projectDir/pub/static" -C /var/www/html "$projectDir" || backup_fail "files.tar.gz (tar exited non-zero)"
    sudo tar -tzf "$backupPath/files.tar.gz" >/dev/null || backup_fail "files.tar.gz is not readable"
    echo "[OK] files.tar.gz: $(du -h "$backupPath/files.tar.gz" | cut -f1)"
    if (cd /var/www/html && sudo zip -rq "$backupPath/files.zip" "$projectDir" -x "$projectDir/var/cache/*" -x "$projectDir/var/page_cache/*" -x "$projectDir/var/session/*" -x "$projectDir/generated/*" -x "$projectDir/pub/static/*"); then echo "[OK] files.zip: $(du -h "$backupPath/files.zip" | cut -f1)"; else echo "[WARN] files.zip failed (files.tar.gz is OK, continuing)"; fi
  elif [ "$keepFiles" = "true" ]; then echo "[SKIP] Files backup - keeping files";
  else echo "[SKIP] Files backup - $webRoot not found"; fi
  # --- DB: sql.gz is REQUIRED, zip is a portable extra ---
  if [ "$keepDb" = "false" ]; then
    dbFound=$(db_sql -N -B -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$dbName'") || backup_fail "cannot connect to MySQL as '$dbUser' (wrong password?)"
    if [ -z "$dbFound" ]; then
      echo "[SKIP] DB backup - database '$dbName' does not exist"
    else
      echo "[BACKUP] DB: $dbName -> db.sql.gz + db.zip ..."
      db_dump --single-transaction --routines --triggers "$dbName" | gzip > "$backupPath/db.sql.gz" || backup_fail "mysqldump of '$dbName'"
      zcat "$backupPath/db.sql.gz" | tail -n 1 | grep -q "Dump completed" || backup_fail "db.sql.gz is incomplete (no 'Dump completed' marker)"
      echo "[OK] db.sql.gz: $(du -h "$backupPath/db.sql.gz" | cut -f1)"
      # Make db.zip for Windows: unzip sql.gz -> sql -> zip
      TMPDB=$(mktemp -d)
      if zcat "$backupPath/db.sql.gz" > "$TMPDB/db.sql" && (cd "$TMPDB" && zip -q "$backupPath/db.zip" db.sql); then echo "[OK] db.zip: $(du -h "$backupPath/db.zip" | cut -f1)"; else echo "[WARN] db.zip failed (db.sql.gz is OK, continuing)"; fi
      rm -rf "$TMPDB"
    fi
  else echo "[SKIP] DB backup - keeping DB"; fi
  echo "[BACKUP] Config: vhost + env.php -> $backupPath/"
  if [ -n "$vhostFile" ]; then sudo cp "$vhostFile" "$backupPath/vhost.conf"; vhostServer=$(site_config_server "$vhostFile"); else vhostServer=none; fi
  [ -f "$webRoot/app/etc/env.php" ] && sudo cp "$webRoot/app/etc/env.php" "$backupPath/env.php" || true
  sudo tee "$backupPath/RESTORE.txt" > /dev/null <<EOF
Backup created: $stamp
Project: $projectDir
Host: $host
DB: $dbName
Files: files.tar.gz (Linux) + files.zip (Windows/portable)
DB dump: db.sql.gz (Linux) + db.zip (Windows/portable)
Vhost: vhost.conf
Webserver: $vhostServer
Env: env.php

TO RESTORE (same or different machine):
  ./restore.sh --backup=$backupPath --projectDir=$projectDir
  ./restore.sh --defaults --backup=$backupPath --projectDir=$projectDir --force
  ./install.sh --restore --backup=$backupPath --projectDir=$projectDir

MANUAL RESTORE (Linux):
  sudo tar -xzf $backupPath/files.tar.gz -C /var/www/html/
  sudo mysql -u $dbUser -p -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`;"
  zcat $backupPath/db.sql.gz | sudo mysql -u $dbUser -p $dbName
  # Apache:
  sudo cp $backupPath/vhost.conf /etc/apache2/sites-available/$projectDir.conf
  sudo a2ensite $projectDir.conf && sudo systemctl reload apache2
  # Nginx:
  sudo cp $backupPath/vhost.conf /etc/nginx/sites-available/$projectDir.conf
  sudo ln -s /etc/nginx/sites-available/$projectDir.conf /etc/nginx/sites-enabled/ && sudo nginx -t && sudo systemctl reload nginx
  echo "127.0.0.1       $host" | sudo tee -a /etc/hosts
  sudo cp $backupPath/env.php /var/www/html/$projectDir/app/etc/env.php

MANUAL RESTORE (Windows):
  Unzip files.zip -> copy to htdocs/$projectDir
  Unzip db.zip -> db.sql -> import in phpMyAdmin
EOF
  echo "[OK] Restore instructions: $backupPath/RESTORE.txt"; echo "[OK] Backup complete: $backupPath"; ls -lh "$backupPath"; echo ""
else
  echo "[WARN] Backup SKIPPED (--noBackup) - files + DB will be lost forever!"
  if [ "$NON_INTERACTIVE" = false ]; then read -p "Are you sure? Type YES to continue without backup: " noBackupConfirm; [ "$noBackupConfirm" = "YES" ] || { echo "Aborted."; exit 1; }; fi
fi
# --- Magento cron: its lines would keep running against deleted files / a dropped DB ---
if [ "$keepFiles" = "false" ] || [ "$keepDb" = "false" ]; then
  if cronNow=$(sudo crontab -u www-data -l 2>/dev/null) && printf '%s\n' "$cronNow" | grep -qF "$webRoot/"; then
    if [ "$doBackup" = "true" ]; then printf '%s\n' "$cronNow" | sudo tee "$backupPath/crontab.txt" > /dev/null; fi
    # Drop whole "#~ MAGENTO START/END" blocks that mention this project, plus any other line that does
    printf '%s\n' "$cronNow" | awk -v r="$webRoot/" '
      /^#~ MAGENTO START/ { inb=1; buf=$0 "\n"; hit=0; next }
      inb { buf=buf $0 "\n"; if (index($0, r)) hit=1; if ($0 ~ /^#~ MAGENTO END/) { if (!hit) printf "%s", buf; inb=0 }; next }
      !index($0, r) { print }
      END { if (inb && !hit) printf "%s", buf }' | sudo crontab -u www-data -
    echo "[OK] Magento cron for $projectDir removed from www-data's crontab"
  else echo "[SKIP] No cron entries for $webRoot"; fi
fi
# --- RabbitMQ vhost + user of this project (local server only; read from env.php before the files go) ---
if [ "$keepDb" = "false" ] && [ -f "$webRoot/app/etc/env.php" ]; then
  mqHost=$(env_get "$webRoot" queue/amqp/host || true)
  if [ -n "$mqHost" ] && _is_local "$mqHost"; then
    rabbitmq_remove "$(env_get "$webRoot" queue/amqp/virtualhost || true)" "$(env_get "$webRoot" queue/amqp/user || true)"
  elif [ -n "$mqHost" ]; then echo "[INFO] RabbitMQ on $mqHost is remote - its vhost/user are left alone"; fi
fi
if [ "$keepVhost" = "false" ]; then
  echo "[REMOVE] Site config for $projectDir"; site_remove "$projectDir"
elif [ "$keepFiles" = "false" ] && grep -qs "include $webRoot/nginx.conf.sample" "/etc/nginx/sites-available/$projectDir.conf"; then
  echo "[WARN] Keeping the Nginx site, but it includes $webRoot/nginx.conf.sample, which is being deleted:"
  echo "       nginx will refuse to reload until the files are back or the site is removed"
fi
if [ "$keepHosts" = "false" ]; then
  hosts_remove "$host"
fi
if [ "$(get_override removeCert false)" = true ]; then ssl_remove "$host";
elif sudo test -f "/etc/letsencrypt/renewal/$host.conf" 2>/dev/null; then
  echo "[INFO] Let's Encrypt certificate for $host kept (a restore reuses it). Delete it: sudo certbot delete --cert-name $host"
fi
if [ "$keepDb" = "false" ]; then echo "[REMOVE] Dropping DB $dbName"; db_sql -e "DROP DATABASE IF EXISTS \`$dbName\`;" && echo "[OK] DB dropped" || echo "[WARN] Could not drop DB"; fi
if [ "$keepFiles" = "false" ]; then if [ -d "$webRoot" ]; then echo "[REMOVE] Deleting $webRoot"; sudo rm -rf "$webRoot"; echo "[OK] Files deleted"; else echo "[SKIP] Files not found"; fi; fi
echo ""; echo "=========================================="; echo "UNINSTALL DONE: $projectDir"
if [ "$doBackup" = "true" ]; then echo "Backup saved: $backupPath"; echo "  - files.tar.gz + files.zip (code + media, no cache/static)"; echo "  - db.sql.gz + db.zip (full DB)"; echo "  - vhost.conf + env.php (+ crontab.txt) + RESTORE.txt"; echo "Restore: ./restore.sh --backup=$backupPath --projectDir=$projectDir"; fi
echo "=========================================="