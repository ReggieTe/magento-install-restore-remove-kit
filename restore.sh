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
      echo "  --host=HOST          Host (default: the backup's host from RESTORE.txt, else <project>.magento.com.local)"
      echo "  --dbName=NAME        DB name (default: = projectDir)"
      echo "  --dbUser=USER        DB user (default: root)"
      echo "  --dbPassword=PASS    DB password (default: Magento_2)"
      echo "  --dbHost=HOST        DB host (default: localhost)"
      echo "  --skipDb             Skip DB restore"
      echo "  --skipFiles          Skip files restore"
      echo "  --skipVhost          Skip vhost/hosts restore"
      echo "  --skipBuild          Skip setup:upgrade + di:compile + static deploy"
      echo "  --force              Replace an existing project/DB without asking (it is BACKED UP first"
      echo "                       with uninstall.sh; nothing is replaced if that backup fails)"
      echo "  --backupDir=PATH     Where that pre-restore backup goes (default: ~/magento-backups)"
      echo "  --webServer=NAME     apache | nginx | auto (default auto: the one running/installed,"
      echo "                       else the one the backup's site config was written for)"
      echo "  --cacheServer=NAME   redis | valkey: what to install if the restored env.php uses Redis on this"
      echo "                       machine and nothing answers there (default redis). RabbitMQ is set up the same way."
      echo "  --defaults           Use defaults, no prompts"
      exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    --skipDb|--skipFiles|--skipVhost|--skipBuild|--force) OVERRIDES["${arg#--}"]="true" ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 1 ;;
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
# Default host: the one the backup was made with (RESTORE.txt), else <project>.magento.com.local
defaultHost="$projectDir.magento.com.local"
if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then
  backupHost=$(grep -i "^Host:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs)
  if [[ "$backupHost" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; then defaultHost="$backupHost"; fi
fi
if [ -n "${OVERRIDES[host]}" ]; then host="${OVERRIDES[host]}";
elif [ "$NON_INTERACTIVE" = true ]; then host="$defaultHost"; echo "[DEFAULT] host = $host";
else read -p "Site host [$defaultHost]: " hostInput; host="${hostInput:-$defaultHost}"; fi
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
get_yn "force" "n" "If /var/www/html/$projectDir or DB '$dbName' already exist, back them up and replace them?"
preBackupDir="${OVERRIDES[backupDir]:-$HOME/magento-backups}"
webRoot="/var/www/html/$projectDir"
echo ""; echo "=========================================="; echo "  CONFIRM RESTORE"; echo "=========================================="
echo "Backup       : $backupInput"; echo "Backup dir   : $BACKUP_DIR"; echo "Restore to   : $webRoot"; echo "Host         : $host -> http://$host/"; echo "DB           : $dbName @ $dbHost (user: $dbUser)"; echo "Skip DB      : $skipDb | Skip Files: $skipFiles | Skip Vhost: $skipVhost | Skip Build: $skipBuild"
echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; else echo "[AUTO] Proceeding (--defaults)"; fi
command_exists() { command -v "$1" >/dev/null 2>&1; }
if ! command_exists tar; then sudo apt-get update -y && sudo apt-get install -y tar; fi
if ! command_exists unzip; then sudo apt-get install -y unzip; fi
if ! command_exists zip; then sudo apt-get install -y zip; fi
if ! command_exists mysql; then echo "[WARN] mysql not found - DB restore will fail. Install mysql-server first."; fi
if [ "$skipVhost" = false ]; then
  # auto: the server running/installed here; on a bare machine, the one the backup's site config was written for
  wsWanted="${OVERRIDES[webServer]:-auto}"
  if [ "$wsWanted" = auto ] && ! _have apache2 && ! _have nginx && [ -f "$BACKUP_DIR/vhost.conf" ]; then wsWanted=$(site_config_server "$BACKUP_DIR/vhost.conf"); fi
  choose_webserver "$wsWanted"
  check_webserver_conflict
fi
# --- Project files or DB already here? Back them up with uninstall.sh BEFORE replacing anything ---
existingFiles=false; existingDb=false
if [ "$skipFiles" = false ] && [ -d "$webRoot" ]; then existingFiles=true; fi
if [ "$skipDb" = false ]; then
  dbFound=$(db_sql -N -B -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$dbName'") || { echo "[ERROR] Cannot connect to MySQL as '$dbUser' - check --dbUser / --dbPassword"; exit 1; }
  if [ -n "$dbFound" ]; then existingDb=true; fi
fi
if [ "$existingFiles" = true ] || [ "$existingDb" = true ]; then
  what=""; [ "$existingFiles" = true ] && what="$webRoot"; [ "$existingDb" = true ] && what="${what:+$what and }DB '$dbName'"
  if [ "$force" != true ]; then
    if [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] $what already exist(s). Use --force to back up and replace, or --skipFiles / --skipDb to keep them."; exit 1; fi
    read -p "$what already exist(s). Back up and replace? (y/n) [n]: " rep; rep=${rep:-n}
    [[ "$rep" =~ ^[Yy]$ ]] || { echo "Aborted. Nothing changed."; exit 1; }
  fi
  echo ""; echo "=== Backing up the current $what before replacing it ==="
  preArgs=(--defaults --projectDir="$projectDir" --host="$host" --dbName="$dbName" --dbUser="$dbUser" --dbHost="$dbHost" --keepVhost --keepHosts --backupDir="$preBackupDir")
  [ "$existingFiles" = true ] || preArgs+=(--keepFiles)
  [ "$existingDb" = true ] || preArgs+=(--keepDb)
  # uninstall.sh backs up first and deletes nothing if the backup fails; the password goes via the environment, not argv
  if ! MAGENTOKIT_DB_PASSWORD="$dbPassword" "$SCRIPT_DIR/uninstall.sh" "${preArgs[@]}"; then
    echo "[ERROR] Backup of the current project failed - nothing was replaced."; exit 1
  fi
  echo "[OK] Previous version backed up in $preBackupDir (newest $projectDir-* folder)"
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
  restorePhp=$(php_version 2>/dev/null || true)
  if [ -z "$restorePhp" ]; then fail "PHP is not installed - cannot set up the $WEBSERVER site (install PHP, then rerun with --skipFiles --skipDb)"
  else
    webserver_setup "$restorePhp"
    kind=$(site_kind "$webRoot"); vhostFile=$(site_file "$projectDir")
    # Reuse the backup's config when it is for this server (custom edits survive). Nginx configs generated by
    # magentokit are rewritten instead: they depend on a per-site sample copy + PHP-FPM version on THIS machine.
    reuseSite=false
    if [ -f "$BACKUP_DIR/vhost.conf" ] && [ "$(site_config_server "$BACKUP_DIR/vhost.conf")" = "$WEBSERVER" ]; then
      reuseSite=true
      # Configs written by magentokit are regenerated (PHP-FPM version, HTTPS if this machine has a certificate)
      if grep -q "managed by magentokit" "$BACKUP_DIR/vhost.conf"; then reuseSite=false; fi
      # A hand-written config pointing at certificates this machine doesn't have would not load
      for crt in $(grep -oE '/etc/letsencrypt/live/[^/[:space:]]+/' "$BACKUP_DIR/vhost.conf" | sort -u); do
        if ! sudo test -d "$crt"; then echo "[INFO] Backup's site uses $crt, which is not on this machine - writing a new site"; reuseSite=false; fi
      done
    fi
    if [ "$reuseSite" = true ]; then
      # Same web server as the backup, hand-written config: keep it, fix paths/host/PHP socket
      echo "[RESTORE] vhost.conf -> $vhostFile"; sudo cp "$BACKUP_DIR/vhost.conf" "$vhostFile"
      OLD_PROJECT=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_PROJECT=$(grep -i "^Project:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
      OLD_HOST=""; if [ -f "$BACKUP_DIR/RESTORE.txt" ]; then OLD_HOST=$(grep -i "^Host:" "$BACKUP_DIR/RESTORE.txt" | cut -d: -f2 | xargs); fi
      if [ -n "$OLD_PROJECT" ] && [ "$OLD_PROJECT" != "$projectDir" ]; then
        if [[ "$OLD_PROJECT" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
          sudo sed -i -E "s#/var/www/html/$OLD_PROJECT([/;[:space:]]|\$)#/var/www/html/$projectDir\1#g; s#/var/log/nginx/$OLD_PROJECT\.#/var/log/nginx/$projectDir.#g" "$vhostFile"; echo "[INFO] Site paths updated: $OLD_PROJECT -> $projectDir"
        else fail "Old project '$OLD_PROJECT' in RESTORE.txt looks wrong - check paths in $vhostFile"; fi
      fi
      if [ -n "$OLD_HOST" ] && [ "$OLD_HOST" != "$host" ]; then
        if [[ "$OLD_HOST" =~ ^[A-Za-z0-9.-]+$ ]]; then sudo sed -i -E "s/(ServerName|ServerAlias|server_name)([[:space:]]+)${OLD_HOST//./\\.}([[:space:];]|\$)/\1\2$host\3/" "$vhostFile"; echo "[INFO] Site host updated: $OLD_HOST -> $host";
        else fail "Old host '$OLD_HOST' in RESTORE.txt looks wrong - check the host name in $vhostFile"; fi
      fi
      if [ "$WEBSERVER" = apache ]; then
        if [ "$kind" = om ]; then sudo sed -i "s|DocumentRoot .*|DocumentRoot $webRoot|" "$vhostFile"; else sudo sed -i "s|DocumentRoot .*|DocumentRoot $webRoot/pub|" "$vhostFile"; fi
      else
        sudo sed -i -E "s|unix:/run/php/php[0-9.]+-fpm\.sock|unix:/run/php/php$restorePhp-fpm.sock|g" "$vhostFile"   # PHP version on THIS machine
      fi
      site_enable "$projectDir" || fail "$WEBSERVER rejected the restored site config $vhostFile"
    else
      if [ -f "$BACKUP_DIR/vhost.conf" ] && [ "$(site_config_server "$BACKUP_DIR/vhost.conf")" = "$WEBSERVER" ]; then echo "[INFO] Regenerating the backup's $WEBSERVER site for this machine (PHP $restorePhp)";
      elif [ -f "$BACKUP_DIR/vhost.conf" ]; then echo "[INFO] Backup's site config is for $(site_config_server "$BACKUP_DIR/vhost.conf"), this machine uses $WEBSERVER - writing a new $WEBSERVER site"; else echo "[CREATE] No site config in backup - writing a new $WEBSERVER site"; fi
      site_write "$kind" "$projectDir" "$host" "$webRoot" "$restorePhp" || fail "Could not set up the $WEBSERVER site for $projectDir"
    fi
  fi
else echo "[SKIP] Vhost/hosts restore"; fi
# --- Services the restored env.php expects (Redis/Valkey, RabbitMQ): setup:upgrade fails without them ---
if [ -f "$webRoot/bin/magento" ] && [ -f "$webRoot/app/etc/env.php" ]; then
  restoreKv="${OVERRIDES[cacheServer]:-redis}"; case "$restoreKv" in redis|valkey) ;; *) restoreKv=redis ;; esac
  seenKv=" "
  for k in cache/frontend/default/backend_options cache/frontend/page_cache/backend_options session/redis; do
    rh=$(env_get "$webRoot" "$k/server" || env_get "$webRoot" "$k/host" || true); [ -n "$rh" ] || continue
    [ "$k" = session/redis ] || case "$(env_get "$webRoot" "${k%/backend_options}/backend" || true)" in *[Rr]edis*) ;; *) continue ;; esac
    [ "$k" != session/redis ] || [ "$(env_get "$webRoot" session/save || true)" = redis ] || continue
    rp=$(env_get "$webRoot" "$k/port" || echo 6379); rpw=$(env_get "$webRoot" "$k/password" || true)
    case "$seenKv" in *" $rh:$rp "*) continue ;; esac; seenKv="$seenKv$rh:$rp "
    if kv_ping "$rh" "$rp" "$rpw"; then continue; fi
    echo ""; echo "=== env.php uses Redis on $rh:$rp - not answering ==="
    # 6379 = the distro service; any other local port = a separate sessions instance like the installers create
    if _is_local "$rh"; then ( cache_server_setup "$restoreKv" "$rh" "$rp" "$rpw" "$([ "$rp" = 6379 ] && echo cache || echo sessions)" ) || fail "Redis/Valkey for $projectDir could not be set up on $rh:$rp"
    else fail "env.php uses Redis on $rh:$rp, which does not answer - fix app/etc/env.php or ./services.sh --projectDir=$projectDir"; fi
  done
  mqHost=$(env_get "$webRoot" queue/amqp/host || true)
  if [ -n "$mqHost" ]; then
    mqPort=$(env_get "$webRoot" queue/amqp/port || echo 5672)
    if _is_local "$mqHost"; then
      echo ""; echo "=== env.php uses RabbitMQ on $mqHost - making sure its vhost + user exist ==="
      ( rabbitmq_setup "$mqHost" "$mqPort" "$(env_get "$webRoot" queue/amqp/virtualhost || echo /)" "$(env_get "$webRoot" queue/amqp/user)" "$(env_get "$webRoot" queue/amqp/password)" ) \
        || fail "RabbitMQ for $projectDir could not be set up - ./services.sh --projectDir=$projectDir"
    elif ! tcp_open "$mqHost" "$mqPort"; then fail "env.php uses RabbitMQ on $mqHost:$mqPort, which is not reachable"; fi
  fi
  if [ "$(env_get "$webRoot" MAGE_MODE || true)" = production ]; then
    echo "[INFO] This is a production backup. Magento cron is NOT installed by restore (a copy would send real customer"
    echo "       emails). On the live server: sudo -u www-data php $webRoot/bin/magento cron:install"
  fi
fi
if [ "$skipBuild" = false ] && [ -d "$webRoot" ] && [ -f "$webRoot/bin/magento" ]; then
  echo ""; echo "=== Rebuilding (setup:upgrade + di:compile + static deploy) ==="; cd "$webRoot"
  sudo -u www-data php bin/magento setup:upgrade || fail "setup:upgrade failed - check env.php / DB"
  sudo -u www-data php bin/magento setup:di:compile || fail "setup:di:compile failed"
  sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB || fail "static-content:deploy failed"
  sudo -u www-data php bin/magento cache:clean || true; sudo -u www-data php bin/magento cache:flush || true; sudo chown -R www-data:www-data .; echo "[OK] Rebuild done"
  # Base URLs live in the DB: point them at THIS host, on https only if this machine has a certificate for it
  if [ "$skipDb" = false ]; then
    curUrl=$(sudo -u www-data php bin/magento config:show web/unsecure/base_url 2>/dev/null | tr -d '[:space:]')
    if ssl_cert_exists "$host"; then wantUrl="https://$host/"; useSecure=1; else wantUrl="http://$host/"; useSecure=0; fi
    if [ -n "$curUrl" ] && [ "$curUrl" != "$wantUrl" ]; then
      echo "[INFO] Base URL $curUrl -> $wantUrl"
      sudo -u www-data php bin/magento setup:store-config:set --base-url="$wantUrl" --base-url-secure="$wantUrl" --use-secure="$useSecure" --use-secure-admin="$useSecure" \
        && sudo -u www-data php bin/magento cache:flush || fail "Could not set the base URL to $wantUrl - bin/magento setup:store-config:set --base-url=$wantUrl"
      if [ "$useSecure" = 0 ] && [[ "$curUrl" == https://* ]]; then echo "[INFO] Was HTTPS: get a certificate with ./ssl.sh --projectDir=$projectDir --host=$host --sslEmail=you@yourdomain"; fi
    fi
  fi
elif [ "$skipBuild" = false ] && [ -f "$webRoot/index.php" ]; then echo "[INFO] OpenMage detected (no bin/magento) - skipping Magento 2 rebuild, clearing cache"; sudo rm -rf "$webRoot/var/cache"/* "$webRoot/var/session"/* 2>/dev/null || true; sudo chown -R www-data:www-data "$webRoot";
else echo "[SKIP] Rebuild"; fi
echo ""; echo "=========================================="
if [ ${#ERRORS[@]} -gt 0 ]; then
  echo "RESTORE FINISHED WITH ${#ERRORS[@]} ERROR(S):"; for e in "${ERRORS[@]}"; do echo "  - $e"; done
  echo "Files: $webRoot | DB: $dbName"; echo "=========================================="; exit 1
fi
echo "RESTORE DONE!"; echo "Store: http://$host/"; echo "Admin: http://$host/admin"; echo "Files: $webRoot"; echo "DB: $dbName"; echo "To rebuild later: cd $webRoot && ./run.sh"; echo "=========================================="