#!/bin/bash
# =====================================================================
# ui.sh - Terminal UI Launcher for Magento Installer
# Uses whiptail (preferred) -> dialog -> plain bash menu (fallback)
# Usage: ./ui.sh
# Commands are run with argument arrays (no eval), so passwords/paths with spaces or
# shell characters are passed through unchanged.
# =====================================================================
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UI=""
if command -v whiptail >/dev/null 2>&1; then UI="whiptail"
elif command -v dialog >/dev/null 2>&1; then UI="dialog"
else UI="bash"; fi
if [ "$UI" = "bash" ]; then
  echo "whiptail/dialog not found. Terminal UI needs whiptail."
  read -p "Install whiptail now? (y/n) [y]: " ans; ans=${ans:-y}
  if [[ "$ans" =~ ^[Yy]$ ]]; then sudo apt-get update -y && sudo apt-get install -y whiptail; UI="whiptail";
  else echo "Continuing with plain bash menu (no TUI)..."; fi
fi
# In bash mode everything shown to the user goes to stderr: stdout is the value captured by $(...)
menu() {
  local title="$1" text="$2"; shift 2
  if [ "$UI" = "whiptail" ]; then whiptail --title "$title" --menu "$text" 20 70 10 "$@" 3>&1 1>&2 2>&3
  elif [ "$UI" = "dialog" ]; then dialog --title "$title" --menu "$text" 20 70 10 "$@" 3>&1 1>&2 2>&3
  else
    { echo ""; echo "=== $title ==="; echo "$text"; } >&2
    local i=1 choice; local keys=()
    while [ $# -gt 0 ]; do echo "  $i) $2" >&2; keys+=("$1"); shift 2; i=$((i+1)); done
    read -p "Choose [1-$((i-1))]: " choice
    [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -lt "$i" ] || return 1
    echo "${keys[$((choice-1))]}"
  fi
}
inputbox() {
  local title="$1" text="$2" default="$3" v
  if [ "$UI" = "whiptail" ]; then whiptail --title "$title" --inputbox "$text" 10 70 "$default" 3>&1 1>&2 2>&3
  elif [ "$UI" = "dialog" ]; then dialog --title "$title" --inputbox "$text" 10 70 "$default" 3>&1 1>&2 2>&3
  else read -p "$text [$default]: " v; echo "${v:-$default}"; fi
}
passwordbox() {
  local title="$1" text="$2" default="$3" v
  if [ "$UI" = "whiptail" ]; then whiptail --title "$title" --passwordbox "$text" 10 70 "$default" 3>&1 1>&2 2>&3
  elif [ "$UI" = "dialog" ]; then dialog --title "$title" --passwordbox "$text" 10 70 "$default" 3>&1 1>&2 2>&3
  else read -s -p "$text [default kept if blank]: " v; echo "" >&2; echo "${v:-$default}"; fi
}
yesno() {
  local title="$1" text="$2" v
  if [ "$UI" = "whiptail" ]; then whiptail --title "$title" --yesno "$text" 12 70
  elif [ "$UI" = "dialog" ]; then dialog --title "$title" --yesno "$text" 12 70
  else printf '%b\n' "$text" >&2; read -p "(y/n) [y]: " v; v=${v:-y}; [[ "$v" =~ ^[Yy]$ ]]; fi
}
msgbox() {
  local title="$1" text="$2"
  if [ "$UI" = "whiptail" ]; then whiptail --title "$title" --msgbox "$text" 20 78
  elif [ "$UI" = "dialog" ]; then dialog --title "$title" --msgbox "$text" 20 78
  else echo ""; echo "=== $title ==="; printf '%b\n' "$text"; read -p "Press ENTER..."; fi
}
# run_with_gauge TITLE LOGFILE COMMAND [ARGS...]
# Runs the command in SCRIPT_DIR, shows progress, returns the command's real exit code.
run_with_gauge() {
  local title="$1" log="$2"; shift 2
  # The job runs in the background and cannot answer a sudo password prompt: ask now, in the terminal.
  if ! sudo -v; then msgbox "Error" "sudo authentication failed - nothing was run."; return 1; fi
  if [ "$UI" = "bash" ]; then
    echo "Running: $title (log: $log)"
    local brc
    ( umask 077; cd "$SCRIPT_DIR" && "$@" ) 2>&1 | tee "$log"; brc=${PIPESTATUS[0]}
    if [ "$brc" != 0 ]; then msgbox "Error" "Command failed (exit $brc).\nLog: $log"; return 1; fi
    return 0
  fi
  local rcfile; rcfile=$(mktemp)
  rm -f "$log"
  (
    umask 077
    cd "$SCRIPT_DIR" || { echo 1 > "$rcfile"; exit 1; }
    if "$@" > "$log" 2>&1 < /dev/null; then echo 0 > "$rcfile"; else echo $? > "$rcfile"; fi
  ) &
  local pid=$! pct=0
  {
    while kill -0 "$pid" 2>/dev/null; do
      sudo -n -v 2>/dev/null || true   # keep the sudo timestamp fresh during long installs
      pct=$((pct+1)); [ $pct -gt 95 ] && pct=95
      echo "XXX"; echo "$pct"; tail -n 1 "$log" 2>/dev/null | cut -c1-60; echo "XXX"
      sleep 2
    done
    echo 100
  } | "$UI" --title "$title" --gauge "Please wait..." 10 70 0
  wait "$pid" 2>/dev/null || true
  local rc; rc=$(cat "$rcfile" 2>/dev/null); rm -f "$rcfile"
  if [ "${rc:-1}" != 0 ]; then
    msgbox "Error" "Command failed (exit ${rc:-unknown}).\nLog: $log\n\nLast lines:\n$(tail -n 15 "$log" 2>/dev/null)"
    return 1
  fi
  return 0
}
ask_webserver() {
  WEB_SERVER=$(menu "Web server" "Which web server should serve the site?" \
    "auto" "Auto (the one running/installed, else Apache)" \
    "apache" "Apache (mod_php)" \
    "nginx" "Nginx (PHP-FPM)") || return 1
}
# ask_services -> SVC_UI_ARGS (--cacheServer / --rabbitmq / Redis DB numbers)
ask_services() {
  local cs dbs
  cs=$(menu "Cache + sessions" "Server for cache, full-page cache and sessions:" \
    "redis" "Redis (apt redis-server)" \
    "valkey" "Valkey (Redis fork; apt valkey-server on Debian 13+/Ubuntu 24.10+)" \
    "none" "None (files + DB)") || return 1
  SVC_UI_ARGS=(--cacheServer="$cs")
  if [ "$cs" != none ]; then
    dbs=$(inputbox "Redis DB numbers" "Cache, page cache and session DB numbers (each project needs its own three):" "0 1 2") || return 1
    read -r d1 d2 d3 <<< "$dbs"
    SVC_UI_ARGS+=(--redisCacheDb="${d1:-0}" --redisPageDb="${d2:-1}" --redisSessionDb="${d3:-2}")
  fi
  if yesno "Queues" "Use RabbitMQ for message queues?\n(vhost + user named after the project, random password)"; then SVC_UI_ARGS+=(--rabbitmq=true); else SVC_UI_ARGS+=(--rabbitmq=false); fi
}
ask_install_settings() {
  local platform="$1"
  if [ "$platform" = "both" ]; then
    PROJECT_DIR=$(inputbox "Project Settings" "Magento 2 project directory:" "magento2") || return 1
    OM_PROJECT=$(inputbox "Project Settings" "OpenMage project directory (must differ):" "openmage") || return 1
    [ -z "$OM_PROJECT" ] && return 1
  else
    PROJECT_DIR=$(inputbox "Project Settings" "Project directory name (also DB name):" "my-project") || return 1
  fi
  [ -z "$PROJECT_DIR" ] && return 1
  if [ "$platform" = "existing" ]; then
    REPO_URL=$(inputbox "Existing Repo" "Git repo URL:" "https://github.com/your-org/your-repo.git") || return 1
    BRANCH=$(inputbox "Existing Repo" "Git branch:" "main") || return 1
    ENV_FILE=$(inputbox "Existing Repo" "Path to env.php to copy (bk/env.php, or 'skip'):" "bk/env.php") || return 1
  fi
  DB_PASSWORD=$(passwordbox "Database" "DB Password:" "Magento_2") || return 1
  ADMIN_USER=$(inputbox "Admin" "Admin username:" "admin") || return 1
  ADMIN_PASS=$(passwordbox "Admin" "Admin password:" "admin123") || return 1
  PRODUCTION=false; PROD_ARGS=()
  if [ "$platform" = magento2 ] || [ "$platform" = existing ]; then
    if yesno "Production" "Production install?\n\nRedis/Valkey for cache + sessions, RabbitMQ for queues, production mode, cron, indexers on schedule, 2FA on, no sample data, then a pre-production check."; then PRODUCTION=true; fi
  fi
  if [ "$PRODUCTION" = true ]; then
    SAMPLE="false"; LOCAL="false"
    ask_services || return 1
    PROD_ARGS=(--production "${SVC_UI_ARGS[@]}")
  else
    if yesno "Options" "Install sample data?"; then SAMPLE="true"; else SAMPLE="false"; fi
    if yesno "Options" "Local dev mode? (disables 2FA, Magento 2 only)"; then LOCAL="true"; else LOCAL="false"; fi
  fi
  SITE_HOST="$PROJECT_DIR.magento.com.local"; SSL_ARGS=(); SCHEME=http
  if [ "$platform" != both ] && yesno "HTTPS" "HTTPS with a Let's Encrypt certificate?\n\nNeeds a public domain whose DNS points at this server, and port 80 open to the internet."; then
    SITE_HOST=$(inputbox "HTTPS" "Public domain (e.g. shop.example.com):" "") || return 1
    [ -n "$SITE_HOST" ] || return 1
    SSL_EMAIL=$(inputbox "HTTPS" "Email for Let's Encrypt expiry notices:" "") || return 1
    SSL_ARGS=(--host="$SITE_HOST" --ssl=true --sslEmail="$SSL_EMAIL"); SCHEME=https
  fi
  ask_webserver || return 1
  local summary="Web server: $WEB_SERVER\nPlatform: $platform\nProject: $PROJECT_DIR\nHost: $SCHEME://$SITE_HOST\nDB: $PROJECT_DIR\nAdmin: $ADMIN_USER\nSample data: $SAMPLE\nLocal: $LOCAL\nProduction: $PRODUCTION ${PROD_ARGS[*]:1}"
  [ "$platform" = "both" ] && summary="$summary\nOpenMage project: $OM_PROJECT"
  [ "$platform" = "existing" ] && summary="$summary\nRepo: $REPO_URL\nBranch: $BRANCH\nEnv: $ENV_FILE"
  if ! yesno "Confirm Install" "$summary\n\nProceed?"; then return 1; fi
  return 0
}
ask_uninstall_settings() {
  PROJECT_DIR=$(inputbox "Uninstall" "Project directory to uninstall:" "my-project") || return 1
  [ -z "$PROJECT_DIR" ] && return 1
  UNINSTALL_FLAGS=()
  if yesno "Uninstall Options" "Keep DB? (No = drop DB)"; then UNINSTALL_FLAGS+=(--keepDb); fi
  if yesno "Uninstall Options" "Keep files? (No = delete /var/www/html/$PROJECT_DIR)"; then UNINSTALL_FLAGS+=(--keepFiles); fi
  if yesno "Backup" "Backup is ON by default.\nSkip backup? (DANGEROUS - files + DB lost forever)"; then UNINSTALL_FLAGS+=(--noBackup); fi
  BACKUP_DIR=$(inputbox "Backup" "Backup directory:" "$HOME/magento-backups") || return 1
  if [ "$UI" = "bash" ]; then read -p "Type '$PROJECT_DIR' to confirm uninstall: " c; [ "$c" = "$PROJECT_DIR" ] || return 1
  else if ! yesno "Confirm Uninstall" "This will BACKUP then DELETE:\n\nProject: $PROJECT_DIR\nOptions: ${UNINSTALL_FLAGS[*]:-none}\nBackup dir: $BACKUP_DIR\n\nProceed?"; then return 1; fi; fi
  return 0
}
ask_restore_settings() {
  BACKUP_PATH=$(inputbox "Restore" "Backup path (folder or .zip/.tar.gz):" "$HOME/magento-backups/my-project-20261214-101500") || return 1
  [ -z "$BACKUP_PATH" ] && return 1
  PROJECT_DIR=$(inputbox "Restore" "Restore to project dir:" "my-project") || return 1
  DB_PASSWORD=$(passwordbox "Restore" "DB Password for THIS machine:" "Magento_2") || return 1
  ask_webserver || return 1
  if ! yesno "Confirm Restore" "Restore backup:\n\nFrom: $BACKUP_PATH\nTo: /var/www/html/$PROJECT_DIR\nDB: $PROJECT_DIR\nWeb server: $WEB_SERVER\n\nIf the project or DB already exist, they are backed up to ~/magento-backups first, then replaced.\n\nProceed?"; then return 1; fi
  return 0
}
while true; do
  ACTION=$(menu "Magento Installer" "Choose an action (arrow keys + ENTER):" \
    "install-magento2" "Install Magento 2 (Fresh)" \
    "install-openmage" "Install OpenMage (Fresh)" \
    "install-existing" "Install Existing Repo (Git clone)" \
    "install-both" "Install Both Fresh (M2 + OpenMage)" \
    "uninstall" "Uninstall (auto-backup first)" \
    "reinstall" "Reinstall (backup + uninstall + install)" \
    "restore" "Restore Backup (same or different machine)" \
    "services" "Add Redis/RabbitMQ / go production (existing M2 project)" \
    "ssl" "HTTPS with Let's Encrypt (installed project)" \
    "preprod" "Pre-production check (read-only)" \
    "quit" "Quit") || break
  case "$ACTION" in
    install-magento2|install-openmage|install-existing|install-both)
      PLATFORM="magento2"
      [ "$ACTION" = "install-openmage" ] && PLATFORM="openmage"
      [ "$ACTION" = "install-existing" ] && PLATFORM="existing"
      [ "$ACTION" = "install-both" ] && PLATFORM="both"
      if ask_install_settings "$PLATFORM"; then
        ARGS=(--defaults --platform="$PLATFORM" --dbPassword="$DB_PASSWORD" --adminUser="$ADMIN_USER" --adminPassword="$ADMIN_PASS" --sampledata="$SAMPLE" --local="$LOCAL" --webServer="$WEB_SERVER" "${PROD_ARGS[@]}" "${SSL_ARGS[@]}")
        if [ "$PLATFORM" = "both" ]; then ARGS+=(--m2Project="$PROJECT_DIR" --omProject="$OM_PROJECT"); else ARGS+=(--projectDir="$PROJECT_DIR"); fi
        [ "$PLATFORM" = "existing" ] && ARGS+=(--repoUrl="$REPO_URL" --branch="$BRANCH" --envFile="$ENV_FILE")
        LOG="/tmp/magento-install-$PROJECT_DIR.log"
        if run_with_gauge "Installing $PLATFORM" "$LOG" ./install.sh "${ARGS[@]}"; then msgbox "Success" "Install DONE: $PROJECT_DIR\n\nStore: $SCHEME://$SITE_HOST/\nAdmin: see the end of the log (path is random for production)\nUser: $ADMIN_USER\n\nLog: $LOG"; fi
      fi
      ;;
    uninstall)
      if ask_uninstall_settings; then
        LOG="/tmp/magento-uninstall-$PROJECT_DIR.log"
        if run_with_gauge "Uninstalling $PROJECT_DIR" "$LOG" ./install.sh --uninstall --defaults --projectDir="$PROJECT_DIR" --backupDir="$BACKUP_DIR" "${UNINSTALL_FLAGS[@]}"; then msgbox "Success" "Uninstall DONE: $PROJECT_DIR\n\nBackup in: $BACKUP_DIR\nLog: $LOG"; fi
      fi
      ;;
    reinstall)
      if ask_install_settings "existing"; then
        KEEP=(); if yesno "Reinstall" "Keep DB on reinstall?"; then KEEP=(--keepDb); fi
        LOG="/tmp/magento-reinstall-$PROJECT_DIR.log"
        ARGS=(--reinstall --defaults --platform=existing --projectDir="$PROJECT_DIR" --dbPassword="$DB_PASSWORD" --adminUser="$ADMIN_USER" --adminPassword="$ADMIN_PASS" --sampledata="$SAMPLE" --local="$LOCAL" --repoUrl="$REPO_URL" --branch="$BRANCH" --envFile="$ENV_FILE" --webServer="$WEB_SERVER" "${PROD_ARGS[@]}" "${SSL_ARGS[@]}" "${KEEP[@]}")
        if run_with_gauge "Reinstalling $PROJECT_DIR" "$LOG" ./install.sh "${ARGS[@]}"; then msgbox "Success" "Reinstall DONE: $PROJECT_DIR\nLog: $LOG"; fi
      fi
      ;;
    restore)
      if ask_restore_settings; then
        LOG="/tmp/magento-restore-$PROJECT_DIR.log"
        if run_with_gauge "Restoring $PROJECT_DIR" "$LOG" ./restore.sh --defaults --backup="$BACKUP_PATH" --projectDir="$PROJECT_DIR" --dbPassword="$DB_PASSWORD" --webServer="$WEB_SERVER" --force; then msgbox "Success" "Restore DONE: $PROJECT_DIR\n\nStore: http://$PROJECT_DIR.magento.com.local/\nLog: $LOG"; fi
      fi
      ;;
    services)
      PROJECT_DIR=$(inputbox "Redis / RabbitMQ" "Magento 2 project directory:" "my-project") || continue
      [ -n "$PROJECT_DIR" ] || continue
      ask_services || continue
      SVC_PROD=(); if yesno "Production" "Also switch $PROJECT_DIR to production?\n(production mode, cron, indexers on schedule, PHP OPcache settings - the store is in maintenance mode while it compiles)"; then SVC_PROD=(--production); fi
      yesno "Confirm" "Project: $PROJECT_DIR\nOptions: ${SVC_UI_ARGS[*]} ${SVC_PROD[*]}\n\nProceed?" || continue
      LOG="/tmp/magento-services-$PROJECT_DIR.log"
      if run_with_gauge "Services for $PROJECT_DIR" "$LOG" ./services.sh --defaults --projectDir="$PROJECT_DIR" "${SVC_UI_ARGS[@]}" "${SVC_PROD[@]}"; then msgbox "Success" "Done: $PROJECT_DIR\nNext: Pre-production check\nLog: $LOG"; fi
      ;;
    ssl)
      PROJECT_DIR=$(inputbox "HTTPS" "Project directory:" "my-project") || continue
      SITE_HOST=$(inputbox "HTTPS" "Public domain pointing at this server (e.g. shop.example.com):" "") || continue
      SSL_EMAIL=$(inputbox "HTTPS" "Email for Let's Encrypt expiry notices:" "") || continue
      [ -n "$PROJECT_DIR" ] && [ -n "$SITE_HOST" ] && [ -n "$SSL_EMAIL" ] || continue
      LOG="/tmp/magento-ssl-$PROJECT_DIR.log"
      if run_with_gauge "HTTPS for $SITE_HOST" "$LOG" ./ssl.sh --projectDir="$PROJECT_DIR" --host="$SITE_HOST" --sslEmail="$SSL_EMAIL"; then msgbox "Success" "https://$SITE_HOST/\nLog: $LOG"; fi
      ;;
    preprod)
      PROJECT_DIR=$(inputbox "Pre-production check" "Magento 2 project directory:" "my-project") || continue
      [ -n "$PROJECT_DIR" ] || continue
      LOG="/tmp/magento-preprod-$PROJECT_DIR.log"
      if run_with_gauge "Checking $PROJECT_DIR" "$LOG" ./preprod-check.sh --projectDir="$PROJECT_DIR"; then R="READY (no FAIL)"; else R="NOT READY - see the FAIL lines"; fi
      msgbox "Pre-production check: $R" "$(grep -E '\[(FAIL|WARN)\]' "$LOG" | head -30)\n\nFull report: $LOG"
      ;;
    quit|*) break ;;
  esac
done
[ "$UI" = "bash" ] || clear
echo "Goodbye!"
