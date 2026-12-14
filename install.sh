#!/bin/bash
set -e
# =====================================================================
# LAUNCHER ONLY - No install/uninstall logic here, just routes to files
#   install-magento2.sh / install-openmage.sh / install-existing.sh
#   uninstall.sh / reinstall.sh / restore.sh
# Usage:
#   ./install.sh                                    -> interactive install menu
#   ./install.sh --defaults --platform=magento2     -> install Magento2
#   ./install.sh --uninstall --projectDir=my-project -> calls uninstall.sh
#   ./install.sh --restore --backup=/tmp/...        -> calls restore.sh
#   ./install.sh --reinstall --platform=existing --projectDir=my-project -> calls reinstall.sh
#   ./install.sh --services --projectDir=shop       -> calls services.sh (Redis/RabbitMQ/production)
#   ./install.sh --preprod --projectDir=shop        -> calls preprod-check.sh
#   ./install.sh --help
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLATFORM=""
NON_INTERACTIVE=false
UNINSTALL=false
RESTORE=false
REINSTALL=false
DELEGATE=""
EXTRA_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true; EXTRA_ARGS+=(--defaults) ;;
    --uninstall|--remove|--delete) UNINSTALL=true ;;
    --restore) RESTORE=true ;;
    --reinstall) REINSTALL=true ;;
    --services) DELEGATE=services.sh ;;
    --preprod|--preprod-check) DELEGATE=preprod-check.sh ;;
    --platform=*) PLATFORM="${arg#*=}" ;;
    --m2Project=*) M2_PROJECT="${arg#*=}" ;;
    --omProject=*) OM_PROJECT="${arg#*=}" ;;
    --help|-h)
      echo "Usage: ./install.sh [options]"
      echo ""
      echo "INSTALL:"
      echo "  ./install.sh"
      echo "  ./install.sh --defaults --platform=magento2"
      echo "  ./install.sh --defaults --platform=openmage"
      echo "  ./install.sh --defaults --platform=existing --projectDir=my-project"
      echo "  ./install.sh --defaults --platform=magento2 --webServer=nginx    (apache | nginx | auto, default auto)"
      echo "  ./install.sh --defaults --platform=both [--m2Project=magento2] [--omProject=openmage]"
      echo ""
      echo "PRODUCTION (Magento 2 / existing repo):"
      echo "  ./install.sh --defaults --platform=magento2 --projectDir=shop --host=shop.example.com --production"
      echo "  ./install.sh --defaults --platform=magento2 --projectDir=shop --production --cacheServer=valkey --redisCacheDb=3 --redisPageDb=4 --redisSessionDb=5"
      echo "  ./install.sh --services --projectDir=shop [--production]   (add Redis/RabbitMQ to an installed project)"
      echo "  ./install.sh --preprod --projectDir=shop [--strict]        (read-only go-live check)"
      echo ""
      echo "UNINSTALL (delegates to uninstall.sh):"
      echo "  ./install.sh --uninstall --projectDir=my-project"
      echo "  ./install.sh --uninstall --defaults --projectDir=my-project"
      echo "  ./install.sh --uninstall --projectDir=my-project --keepDb"
      echo "  ./install.sh --uninstall --projectDir=my-project --noBackup"
      echo ""
      echo "RESTORE (delegates to restore.sh):"
      echo "  ./install.sh --restore --backup=~/magento-backups/my-project-20261214-101500"
      echo "  ./install.sh --restore --defaults --backup=/tmp/my-project-backup.zip --projectDir=my-project"
      echo "  ./install.sh --restore --backup=~/magento-backups/my-project-20261214-101500 --projectDir=my-project --dbPassword=NewPass123 --force"
      echo ""
      echo "REINSTALL (delegates to reinstall.sh):"
      echo "  ./install.sh --reinstall --platform=existing --projectDir=my-project"
      echo "  ./install.sh --reinstall --defaults --platform=magento2 --projectDir=test"
      echo ""
      echo "DIRECT:"
      echo "  ./uninstall.sh --projectDir=my-project"
      echo "  ./restore.sh --backup=~/magento-backups/my-project-20261214-101500"
      echo "  ./reinstall.sh --platform=existing --projectDir=my-project"
      echo "  ./install-existing.sh --defaults --projectDir=my-project"
      echo "  ./install-web.sh"
      echo "  ./ui.sh"
      exit 0
      ;;
    --*) EXTRA_ARGS+=("$arg") ;;
    *) EXTRA_ARGS+=("$arg") ;;
  esac
done

# --- SERVICES / PRE-PRODUCTION CHECK ---
if [ -n "$DELEGATE" ]; then
  [ -f "$SCRIPT_DIR/$DELEGATE" ] || { echo "[ERROR] $DELEGATE not found"; exit 1; }
  chmod +x "$SCRIPT_DIR/$DELEGATE"; echo "[LAUNCHER] Delegating to $DELEGATE..."
  exec "$SCRIPT_DIR/$DELEGATE" "${EXTRA_ARGS[@]}"
fi

# --- REINSTALL: delegate to reinstall.sh ---
if [ "$REINSTALL" = true ]; then
  if [ ! -f "$SCRIPT_DIR/reinstall.sh" ]; then echo "[ERROR] reinstall.sh not found"; exit 1; fi
  chmod +x "$SCRIPT_DIR/reinstall.sh"
  echo "[LAUNCHER] Delegating to reinstall.sh..."
  if [ -n "$PLATFORM" ]; then EXTRA_ARGS+=(--platform="$PLATFORM"); fi
  exec "$SCRIPT_DIR/reinstall.sh" "${EXTRA_ARGS[@]}"
fi

# --- UNINSTALL: delegate to uninstall.sh, nothing else here ---
if [ "$UNINSTALL" = true ]; then
  if [ ! -f "$SCRIPT_DIR/uninstall.sh" ]; then echo "[ERROR] uninstall.sh not found"; exit 1; fi
  chmod +x "$SCRIPT_DIR/uninstall.sh"
  echo "[LAUNCHER] Delegating to uninstall.sh..."
  exec "$SCRIPT_DIR/uninstall.sh" "${EXTRA_ARGS[@]}"
fi

# --- RESTORE: delegate to restore.sh ---
if [ "$RESTORE" = true ]; then
  if [ ! -f "$SCRIPT_DIR/restore.sh" ]; then echo "[ERROR] restore.sh not found"; exit 1; fi
  chmod +x "$SCRIPT_DIR/restore.sh"
  echo "[LAUNCHER] Delegating to restore.sh..."
  exec "$SCRIPT_DIR/restore.sh" "${EXTRA_ARGS[@]}"
fi

# --- INSTALL: pick platform ---
if [ -z "$PLATFORM" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then
    echo "[ERROR] --defaults needs --platform=magento2 | openmage | existing | both"
    exit 1
  fi
  echo "=========================================="
  echo "  CHOOSE INSTALL MODE"
  echo "=========================================="
  echo "  1) Magento 2.4.7-p3 - Fresh"
  echo "  2) OpenMage LTS - Fresh"
  echo "  3) Existing Repo - Clone Git repo"
  echo "  4) Both Fresh (Magento2 + OpenMage)"
  echo "  5) Uninstall - Backup + Delete"
  echo "  6) Restore - From backup (same or different machine)"
  echo "  7) Reinstall - Backup + Uninstall + Install"
  echo "  8) Redis / RabbitMQ / production for an installed Magento 2 project"
  echo "  9) Pre-production check (read-only)"
  echo "=========================================="
  read -p "Choose [1-9]: " choice
  case "$choice" in
    1) PLATFORM="magento2" ;;
    2) PLATFORM="openmage" ;;
    3) PLATFORM="existing" ;;
    4) PLATFORM="both" ;;
    5)
      echo "[LAUNCHER] Delegating to uninstall.sh..."
      chmod +x "$SCRIPT_DIR/uninstall.sh"
      exec "$SCRIPT_DIR/uninstall.sh"
      ;;
    6)
      echo "[LAUNCHER] Delegating to restore.sh..."
      chmod +x "$SCRIPT_DIR/restore.sh"
      exec "$SCRIPT_DIR/restore.sh"
      ;;
    7)
      echo "[LAUNCHER] Delegating to reinstall.sh..."
      chmod +x "$SCRIPT_DIR/reinstall.sh"
      exec "$SCRIPT_DIR/reinstall.sh"
      ;;
    8|9)
      f=services.sh; [ "$choice" = 9 ] && f=preprod-check.sh
      read -p "Project directory: " p; [ -n "$p" ] || { echo "Project directory is required"; exit 1; }
      echo "[LAUNCHER] Delegating to $f..."; chmod +x "$SCRIPT_DIR/$f"
      exec "$SCRIPT_DIR/$f" --projectDir="$p"
      ;;
    *) echo "Invalid"; exit 1 ;;
  esac
fi

run_installer() {
  local name="$1" file="$2"; shift 2
  echo ""; echo "=========================================="; echo "  INSTALLING: $name"; echo "=========================================="
  [ -f "$SCRIPT_DIR/$file" ] || { echo "[ERROR] $file not found"; exit 1; }
  chmod +x "$SCRIPT_DIR/$file"
  "$SCRIPT_DIR/$file" "${EXTRA_ARGS[@]}" "$@"
}
# "both" = two separate projects. --projectDir/--host/--dbName would make them share one folder/DB
# (the second install would overwrite the first), so they are refused here.
run_both() {
  local a
  for a in "${EXTRA_ARGS[@]}"; do
    case "$a" in --projectDir=*|--host=*|--dbName=*) echo "[ERROR] --platform=both installs two projects: use --m2Project=NAME --omProject=NAME instead of ${a%%=*}"; exit 1 ;; esac
  done
  if [ "$NON_INTERACTIVE" = false ]; then
    [ -n "$M2_PROJECT" ] || { read -p "Magento 2 project directory [magento2]: " M2_PROJECT; }
    [ -n "$OM_PROJECT" ] || { read -p "OpenMage project directory [openmage]: " OM_PROJECT; }
  fi
  local m2="${M2_PROJECT:-magento2}" om="${OM_PROJECT:-openmage}"
  if [ "$m2" = "$om" ]; then echo "[ERROR] --m2Project and --omProject must be different (both are '$m2')"; exit 1; fi
  run_installer "Magento 2.4.7-p3" "install-magento2.sh" --projectDir="$m2"
  run_installer "OpenMage LTS" "install-openmage.sh" --projectDir="$om"
}

case "$PLATFORM" in
  magento2|m2) run_installer "Magento 2.4.7-p3" "install-magento2.sh" ;;
  openmage|om) run_installer "OpenMage LTS" "install-openmage.sh" ;;
  existing|repo) run_installer "Existing Repo" "install-existing.sh" ;;
  both|all) run_both ;;
  *) echo "Unknown platform: $PLATFORM"; exit 1 ;;
esac
echo ""; echo "ALL DONE - Platform: $PLATFORM"