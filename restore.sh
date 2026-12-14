#!/bin/bash
set -e
# =====================================================================
# restore.sh - Restore a backup created by uninstall.sh
# Works on SAME machine or DIFFERENT machine.
# Handles: files.tar.gz / files.zip + db.sql.gz / db.zip / db.sql
# Usage:
#   ./restore.sh                                            -> interactive
#   ./restore.sh --defaults --backup=~/magento-backups/my-project-20261214-101500
#   ./restore.sh --backup=/tmp/my-project.zip --projectDir=my-project
#   ./restore.sh --backup=/tmp/backup.tar.gz --projectDir=my-project --dbName=my-project
#   ./restore.sh --help
# Exit code is 1 if any step failed (summary of failures printed at the end).
# =====================================================================
set -o pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
ERRORS=()
fail() { echo "[ERROR] $1"; ERRORS+=("$1"); }
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      echo "Usage: ./restore.sh [options]"
      echo "  --backup=PATH        Backup folder OR single file (.tar.gz / .zip / .sql.gz)"
      echo "                       e.g. ~/magento-backups/my-project-20261214-101500"
      echo "                       e.g. /tmp/my-project-backup.zip"
      echo "  --projectDir=NAME    Project to restore to (default: from backup folder name)"
      echo "  --host=HOST          Host (default: <project>.magento.com.local)"
      echo "  --dbName=NAME        DB name (default: = projectDir)"
      echo "  --dbUser=USER        DB user (default: root)"
      echo "  --dbPassword=PASS    DB password (default: Magento_2)"
      echo "  --dbHost=HOST        DB host (default: localhost)"
      echo "  --skipDb             Skip DB restore"
      echo "  --skipFiles          Skip files restore"
      echo "  --skipVhost          Skip vhost/hosts restore"
      echo "  --skipBuild          Skip setup:upgrade + di:compile + static deploy"
      echo "  --force              Overwrite existing project without asking"
      echo "  --defaults           Use defaults, no prompts"
      exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    --skipDb|--skipFiles|--skipVhost|--skipBuild|--force) OVERRIDES["${arg#--}"]="true" ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 1 ;;
  esac
done
get_val() {
  local varname="$1" default="$2" prompt="$3" is_secret="${4:-false}"
  if [ -n "${OVERRIDES[$varname]+x}" ]; then eval "$varname=\"\${OVERRIDES[$varname]}\""; if [ "$is_secret" = "secret" ]; then echo "[ARG] $varname = ***"; else echo "[ARG] $varname = ${OVERRIDES[$varname]}"; fi; return; fi
  if [ "$NON_INTERACTIVE" = true ]; then eval "$varname=\"\$default\""; if [ "$is_secret" = "secret" ]; then echo "[DEFAULT] $varname = ***"; else echo "[DEFAULT] $varname = $default"; fi; return; fi
  local input=""
  if [ "$is_secret" = "secret" ]; then read -s -p "$prompt [$default]: " input; echo ""; else read -p "$prompt [$default]: " input; fi
  if [ -z "$input" ]; then input="$default"; fi
  eval "$varname=\"\$input\""
}
get_yn() {
  local varname="$1" default="$2" prompt="$3"
  if [ -n "${OVERRIDES[$varname]+x}" ]; then local v="${OVERRIDES[$varname]}"; case "$v" in y|Y|yes|YES|true|TRUE|1) v="true" ;; *) v="false" ;; esac; eval "$varname=\"\$v\""; echo "[ARG] $varname = $v"; return; fi
  if [ "$NON_INTERACTIVE" = true ]; then local d; case "$default" in y|Y|yes|YES|true|TRUE|1) d="true" ;; *) d="false" ;; esac; eval "$varname=\"\$d\""; echo "[DEFAULT] $varname = $d"; return; fi
  local input=""; read -p "$prompt (y/n) [$default]: " input; if [ -z "$input" ]; then input="$default"; fi
  case "$input" in y|Y|yes|YES|true|TRUE) input="true" ;; *) input="false" ;; esac; eval "$varname=\"\$input\""
}
echo "=========================================="; echo "  RESTORE BACKUP"; echo "=========================================="
if [ -n "${OVERRIDES[backup]+x}" ]; then backupInput="${OVERRIDES[backup]}";
elif [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] --defaults needs --backup=PATH"; echo "Example: ./restore.sh --defaults --backup=~/magento-backups/my-project-20261214-101500"; exit 1;
else
  echo "Where is the backup?"
  echo "  Examples:"
  echo "    ~/magento-backups/my-project-20261214-101500   (folder from uninstall.sh)"
  echo "    /tmp/my-project-backup.zip                         (single zip file)"
  echo "    /tmp/my-project-files.tar.gz                       (single tar.gz)"
  echo ""
  for bd in "$HOME/magento-backups" /tmp/magento-backups; do if [ -d "$bd" ]; then echo "Recent backups in $bd:"; ls -1dt "$bd"/* 2>/dev/null | head -10 | nl; echo ""; fi; done
  read -p "Backup path: " backupInput
fi
[ -z "$backupInput" ] && { echo "[ERROR] Backup path is required"; exit 1; }
backupInput="${backupInput/#\~/$HOME}"
BACKUP_DIR=""; TEMP_EXTRACT=""
if [ -f "$backupInput" ]; then
  echo "[INFO] Backup is a single file: $backupInput"
  TEMP_EXTRACT=$(mktemp -d); BACKUP_DIR="$TEMP_EXTRACT"
  if [[ "$backupInput" == *.zip ]]; then command -v unzip >/dev/null 2>&1 || sudo apt-get install -y unzip; unzip -q "$backupInput" -d "$TEMP_EXTRACT";
  elif [[ "$backupInput" == *.tar.gz ]] || [[ "$backupInput" == *.tgz ]]; then tar -xzf "$backupInput" -C "$TEMP_EXTRACT";
  elif [[ "$backupInput" == *.tar ]]; then tar -xf "$backupInput" -C "$TEMP_EXTRACT";
  else echo "[ERROR] Unknown file type: $backupInput (need .zip / .tar.gz)"; exit 1; fi
  echo "[INFO] Extracted to $TEMP_EXTRACT"
elif [ -d "$backupInput" ]; then BACKUP_DIR="$backupInput";
else echo "[ERROR] Backup not found: $backupInput"; exit 1; fi
echo "[INFO] Backup dir: $BACKUP_DIR"; ls -lh "$BACKUP_DIR" | head -20
DETECTED_PROJECT=""; BASE_NAME=$(basename "$BACKUP_DIR")
is_backup_folder() { [ -f "$1/files.tar.gz" ] || [ -f "$1/files.zip" ] || [ -f "$1/db.sql.gz" ] || [ -f "$1/RESTORE.txt" ]; }
if [ -n "$TEMP_EXTRACT" ]; then
  if [ -d "$TEMP_EXTRACT" ] && ! is_backup_folder "$TEMP_EXTRACT"; then
    DIRS=$(find "$TEMP_EXTRACT" -maxdepth 1 -mindepth 1 -type d | head -1)
    if [ -n "$DIRS" ] && is_backup_folder "$DIRS"; then
      # A zipped/tarred uninstall.sh backup folder (e.g. my-project-20261214-101500/files.tar.gz ...)
      BACKUP_DIR="$DIRS"; DETECTED_PROJECT=$(basename "$DIRS" | sed -E 's/-[0-9]{8}-[0-9]{6}$//')
      echo "[INFO] Archive contains a backup folder: $(basename "$DIRS")"
    elif [ -n "$DIRS" ] && [ -f "$DIRS/app/etc/env.php" ]; then DETECTED_PROJECT=$(basename "$DIRS"); BACKUP_DIR="$DIRS"; fi
  fi
else
  DETECTED_PROJECT=$(echo "$BASE_NAME" | sed -E 's/-[0-9]{8}-[0-9]{6}$//')
  if [ -z "$DETECTED_PROJECT" ]; then DETECTED_PROJECT="$BASE_NAME"; fi
fi
if [ -z "$DETECTED_PROJECT" ] && [ -f "$BACKUP_DIR/RESTORE.txt" ]; then DETECTED_PROJECT=$(grep -i "^Project:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
if [ -z "$DETECTED_PROJECT" ]; then DETECTED_PROJECT="my-project"; fi
get_val "projectDir" "$DETECTED_PROJECT" "Project directory to restore to (will be /var/www/html/<project>)"
check_project_name "$projectDir"
if [ -n "${OVERRIDES[host]}" ]; then host="${OVERRIDES[host]}";
elif [ "$NON_INTERACTIVE" = true ]; then host="$projectDir.magento.com.local";
else read -p "Site host [$projectDir.magento.com.local]: " hostInput; if [ -z "$hostInput" ]; then host="$projectDir.magento.com.local"; else host="$hostInput"; fi; fi
check_host_name "$host"
get_val "dbHost" "localhost" "DB Host"
if [ -n "${OVERRIDES[dbName]}" ]; then dbName="${OVERRIDES[dbName]}";
elif [ "$NON_INTERACTIVE" = true ]; then dbName="$projectDir";
else read -p "DB Name [$projectDir]: " dbInput; if [ -z "$dbInput" ]; then dbName="$projectDir"; else dbName="$dbInput"; fi; fi
check_db_name "$dbName"
get_val "dbUser" "root" "DB User"
get_val "dbPassword" "Magento_2" "DB Password (for THIS machine, not old machine)" "secret"
mysql_login "$dbUser" "$dbPassword" "$dbHost"
trap 'rm -f "$MYSQL_CNF"; [ -n "$TEMP_EXTRACT" ] && rm -rf "$TEMP_EXTRACT"' EXIT
get_yn "skipDb" "n" "Skip DB restore?"
get_yn "skipFiles" "n" "Skip files restore?"
get_yn "skipVhost" "n" "Skip vhost/hosts restore?"
get_yn "skipBuild" "n" "Skip rebuild (setup:upgrade + di:compile + static deploy)?"
get_yn "force" "n" "Overwrite existing /var/www/html/$projectDir if it exists?"
webRoot="/var/www/html/$projectDir"
vhostFile="/etc/apache2/sites-available/$projectDir.conf"
echo ""; echo "=========================================="; echo "  CONFIRM RESTORE"; echo "=========================================="
echo "Backup       : $backupInput"; echo "Backup dir   : $BACKUP_DIR"; echo "Restore to   : $webRoot"; echo "Host         : $host -> http://$host/"; echo "DB           : $dbName @ $dbHost (user: $dbUser)"; echo "Skip DB      : $skipDb | Skip Files: $skipFiles | Skip Vhost: $skipVhost | Skip Build: $skipBuild"
echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; else echo "[AUTO] Proceeding (--defaults)"; fi
command_exists() { command -v "$1" >/dev/null 2>&1; }
if ! command_exists tar; then sudo apt-get update -y && sudo apt-get install -y tar; fi
if ! command_exists unzip; then sudo apt-get install -y unzip; fi
if ! command_exists zip; then sudo apt-get install -y zip; fi
if ! command_exists mysql; then echo "[WARN] mysql not found - DB restore will fail. Install mysql-server first."; fi
if ! command_exists apache2; then echo "[WARN] apache2 not found - vhost restore will fail."; fi
if [ -d "$webRoot" ] && [ "$skipFiles" = false ]; then
  if [ "$force" = true ]; then echo "[AUTO] $webRoot exists - deleting (--force)"; sudo rm -rf "$webRoot";
  elif [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] $webRoot already exists. Use --force to overwrite it, or --skipFiles to keep it."; exit 1;
  else read -p "WARNING: $webRoot already exists. Delete it? (y/n) [n]: " del; del=${del:-n}; if [[ "$del" =~ ^[Yy]$ ]]; then sudo rm -rf "$webRoot"; else echo "Aborted. Use --force or --skipFiles to keep it."; exit 1; fi; fi
fi
if [ "$skipFiles" = false ]; then
  echo ""; echo "=== Restoring Files ==="
  if [ -f "$BACKUP_DIR/files.tar.gz" ]; then
    echo "[RESTORE] files.tar.gz -> $webRoot"; sudo mkdir -p /var/www/html; sudo tar -xzf "$BACKUP_DIR/files.tar.gz" -C /var/www/html/
    OLD_PROJECT=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_PROJECT=$(grep -i "^Project:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
    if [ -n "$OLD_PROJECT" ] && [ "$OLD_PROJECT" != "$projectDir" ] && [ -d "/var/www/html/$OLD_PROJECT" ]; then echo "[INFO] Backup was for '$OLD_PROJECT', renaming to '$projectDir'"; sudo mv "/var/www/html/$OLD_PROJECT" "$webRoot"; fi
    echo "[OK] Files restored from files.tar.gz"
  elif [ -f "$BACKUP_DIR/files.zip" ]; then
    echo "[RESTORE] files.zip -> $webRoot"; sudo mkdir -p /var/www/html; sudo unzip -q "$BACKUP_DIR/files.zip" -d /var/www/html/
    OLD_PROJECT=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_PROJECT=$(grep -i "^Project:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
    if [ -n "$OLD_PROJECT" ] && [ "$OLD_PROJECT" != "$projectDir" ] && [ -d "/var/www/html/$OLD_PROJECT" ]; then sudo mv "/var/www/html/$OLD_PROJECT" "$webRoot"; fi
    echo "[OK] Files restored from files.zip"
  elif [ -f "$BACKUP_DIR/app/etc/env.php" ]; then
    echo "[RESTORE] Backup dir is project files -> copy to $webRoot"; sudo mkdir -p "$webRoot"; sudo cp -a "$BACKUP_DIR/." "$webRoot/"; echo "[OK] Files copied"
  else
    FOUND_TAR=$(ls "$BACKUP_DIR"/*.tar.gz 2>/dev/null | head -1 || true); FOUND_ZIP=$(ls "$BACKUP_DIR"/*.zip 2>/dev/null | head -1 || true)
    if [ -n "$FOUND_TAR" ]; then echo "[RESTORE] $FOUND_TAR -> /var/www/html/"; sudo tar -xzf "$FOUND_TAR" -C /var/www/html/;
    elif [ -n "$FOUND_ZIP" ]; then echo "[RESTORE] $FOUND_ZIP -> /var/www/html/"; sudo unzip -q "$FOUND_ZIP" -d /var/www/html/; OLD_PROJECT=$(basename "$FOUND_ZIP" .zip); if [ -d "/var/www/html/$OLD_PROJECT" ] && [ "$OLD_PROJECT" != "$projectDir" ]; then sudo mv "/var/www/html/$OLD_PROJECT" "$webRoot"; fi;
    else echo "[ERROR] No files backup found in $BACKUP_DIR (need files.tar.gz / files.zip / app/etc/env.php)"; ls -lh "$BACKUP_DIR"; exit 1; fi
  fi
  sudo chown -R www-data:www-data "$webRoot"
  sudo find "$webRoot/var" "$webRoot/generated" "$webRoot/vendor" "$webRoot/pub/static" "$webRoot/pub/media" "$webRoot/app/etc" -type f -exec chmod g+w {} + 2>/dev/null || true
  sudo find "$webRoot/var" "$webRoot/generated" "$webRoot/vendor" "$webRoot/pub/static" "$webRoot/pub/media" "$webRoot/app/etc" -type d -exec chmod g+ws {} + 2>/dev/null || true
  sudo chmod u+x "$webRoot/bin/magento" 2>/dev/null || true
else echo "[SKIP] Files restore"; fi
# Set this machine's DB credentials in env.php. Values go in on stdin (NUL-separated), never into PHP code,
# so quotes or $ in a password can't break or inject anything.
update_env_php() {
  sudo chown www-data:www-data "$webRoot/app/etc/env.php"
  printf '%s\0%s\0%s\0%s' "$dbHost" "$dbName" "$dbUser" "$dbPassword" | sudo -u www-data php -r '
    [$h, $n, $u, $p] = explode("\0", stream_get_contents(STDIN));
    $f = $argv[1]; $c = include $f;
    if (!is_array($c)) { fwrite(STDERR, "env.php did not return an array\n"); exit(1); }
    $c["db"]["connection"]["default"]["host"] = $h;
    $c["db"]["connection"]["default"]["dbname"] = $n;
    $c["db"]["connection"]["default"]["username"] = $u;
    $c["db"]["connection"]["default"]["password"] = $p;
    exit(file_put_contents($f, "<?php\nreturn " . var_export($c, true) . ";\n") === false ? 1 : 0);
  ' -- "$webRoot/app/etc/env.php"
}
if [ -f "$BACKUP_DIR/env.php" ] && [ -d "$webRoot" ]; then
  echo ""; echo "=== Restoring env.php ==="; sudo mkdir -p "$webRoot/app/etc"; sudo cp "$BACKUP_DIR/env.php" "$webRoot/app/etc/env.php"; echo "[OK] env.php copied from backup"
  if update_env_php; then echo "[OK] env.php DB credentials updated for this machine (host=$dbHost, db=$dbName, user=$dbUser)"; else fail "Could not update DB credentials in $webRoot/app/etc/env.php - edit it by hand"; fi
elif [ -f "$webRoot/app/etc/env.php" ]; then
  echo "[INFO] app/etc/env.php already exists in restored files - updating DB credentials for this machine"
  if update_env_php; then echo "[OK] env.php DB credentials updated"; else fail "Could not update DB credentials in $webRoot/app/etc/env.php - edit it by hand"; fi
else echo "[WARN] No env.php in backup or project - you will need to create it manually or run setup:install (OpenMage uses app/etc/local.xml instead)"; fi
if [ "$skipDb" = false ]; then
  echo ""; echo "=== Restoring Database ==="
  db_import() { if db_sql "$dbName"; then echo "[OK] DB restored from $1"; else fail "DB import from $1 failed"; fi; }
  if ! db_sql -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`;"; then fail "Could not create DB '$dbName' - check user/password";
  elif [ -f "$BACKUP_DIR/db.sql.gz" ]; then echo "[RESTORE] db.sql.gz -> $dbName"; if zcat "$BACKUP_DIR/db.sql.gz" | db_sql "$dbName"; then echo "[OK] DB restored from db.sql.gz"; else fail "DB import from db.sql.gz failed"; fi
  elif [ -f "$BACKUP_DIR/db.sql" ]; then echo "[RESTORE] db.sql -> $dbName"; db_import db.sql < "$BACKUP_DIR/db.sql"
  elif [ -f "$BACKUP_DIR/db.zip" ]; then
    echo "[RESTORE] db.zip -> $dbName (unzip to temp, import)"; TMPDB=$(mktemp -d); unzip -q "$BACKUP_DIR/db.zip" -d "$TMPDB"; SQLFILE=$(find "$TMPDB" -name "*.sql" | head -1)
    if [ -n "$SQLFILE" ]; then db_import db.zip < "$SQLFILE"; else fail "No .sql file inside db.zip"; fi; rm -rf "$TMPDB"
  else
    FOUND_SQLGZ=$(ls "$BACKUP_DIR"/*.sql.gz 2>/dev/null | head -1 || true); FOUND_SQL=$(ls "$BACKUP_DIR"/*.sql 2>/dev/null | head -1 || true)
    if [ -n "$FOUND_SQLGZ" ]; then echo "[RESTORE] $FOUND_SQLGZ -> $dbName"; if zcat "$FOUND_SQLGZ" | db_sql "$dbName"; then echo "[OK] DB restored"; else fail "DB import from $FOUND_SQLGZ failed"; fi
    elif [ -n "$FOUND_SQL" ]; then echo "[RESTORE] $FOUND_SQL -> $dbName"; db_import "$(basename "$FOUND_SQL")" < "$FOUND_SQL"
    else fail "No DB backup found in $BACKUP_DIR (need db.sql.gz / db.sql / db.zip)"; fi
  fi
else echo "[SKIP] DB restore"; fi
if [ "$skipVhost" = false ]; then
  echo ""; echo "=== Restoring Vhost + Hosts ==="
  hosts_add "$host"
  if [ -f "$BACKUP_DIR/vhost.conf" ]; then
    echo "[RESTORE] vhost.conf -> $vhostFile"; sudo cp "$BACKUP_DIR/vhost.conf" "$vhostFile"
    OLD_PROJECT=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_PROJECT=$(grep -i "^Project:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
    OLD_HOST=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_HOST=$(grep -i "^Host:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
    if [ -n "$OLD_PROJECT" ] && [ "$OLD_PROJECT" != "$projectDir" ]; then sudo sed -i "s|/var/www/html/$OLD_PROJECT|/var/www/html/$projectDir|g" "$vhostFile"; echo "[INFO] Vhost DocumentRoot updated: $OLD_PROJECT -> $projectDir"; fi
    if [ -n "$OLD_HOST" ] && [ "$OLD_HOST" != "$host" ]; then
      if [[ "$OLD_HOST" =~ ^[A-Za-z0-9.-]+$ ]]; then sudo sed -i -E "s/(ServerName|ServerAlias)([[:space:]]+)${OLD_HOST//./\\.}([[:space:]]|\$)/\1\2$host\3/" "$vhostFile"; echo "[INFO] Vhost ServerName updated: $OLD_HOST -> $host";
      else fail "Old host '$OLD_HOST' in RESTORE.txt looks wrong - check ServerName in $vhostFile"; fi
    fi
    sudo sed -i "s|DocumentRoot .*|DocumentRoot $webRoot/pub|" "$vhostFile" 2>/dev/null || true
    if [ ! -f "$webRoot/pub/index.php" ] && [ -f "$webRoot/index.php" ]; then sudo sed -i "s|DocumentRoot .*|DocumentRoot $webRoot|" "$vhostFile"; echo "[INFO] Detected OpenMage (no pub/index.php) - DocumentRoot set to $webRoot"; fi
  else
    echo "[CREATE] No vhost.conf in backup - creating new vhost for $host"
    DOCROOT="$webRoot/pub"; if [ ! -f "$webRoot/pub/index.php" ] && [ -f "$webRoot/index.php" ]; then DOCROOT="$webRoot"; fi
    sudo tee "$vhostFile" > /dev/null <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot $DOCROOT
    ServerName $host
    <Directory $webRoot>
        Options FollowSymlinks
        AllowOverride All
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
EOF
  fi
  sudo a2ensite "$projectDir.conf" 2>/dev/null || true; sudo a2enmod rewrite 2>/dev/null || true; sudo systemctl reload apache2 || sudo service apache2 reload || true; echo "[OK] Vhost restored: $host -> $webRoot"
else echo "[SKIP] Vhost/hosts restore"; fi
if [ "$skipBuild" = false ] && [ -d "$webRoot" ] && [ -f "$webRoot/bin/magento" ]; then
  echo ""; echo "=== Rebuilding (setup:upgrade + di:compile + static deploy) ==="; cd "$webRoot"
  sudo -u www-data php bin/magento setup:upgrade || fail "setup:upgrade failed - check env.php / DB"
  sudo -u www-data php bin/magento setup:di:compile || fail "setup:di:compile failed"
  sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB || fail "static-content:deploy failed"
  sudo -u www-data php bin/magento cache:clean || true; sudo -u www-data php bin/magento cache:flush || true; sudo chown -R www-data:www-data .; echo "[OK] Rebuild done"
elif [ "$skipBuild" = false ] && [ -f "$webRoot/index.php" ]; then echo "[INFO] OpenMage detected (no bin/magento) - skipping Magento 2 rebuild, clearing cache"; sudo rm -rf "$webRoot/var/cache"/* "$webRoot/var/session"/* 2>/dev/null || true; sudo chown -R www-data:www-data "$webRoot";
else echo "[SKIP] Rebuild"; fi
echo ""; echo "=========================================="
if [ ${#ERRORS[@]} -gt 0 ]; then
  echo "RESTORE FINISHED WITH ${#ERRORS[@]} ERROR(S):"; for e in "${ERRORS[@]}"; do echo "  - $e"; done
  echo "Files: $webRoot | DB: $dbName"; echo "=========================================="; exit 1
fi
echo "RESTORE DONE!"; echo "Store: http://$host/"; echo "Admin: http://$host/admin"; echo "Files: $webRoot"; echo "DB: $dbName"; echo "To rebuild later: cd $webRoot && ./run.sh"; echo "=========================================="