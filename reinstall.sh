#!/bin/bash
set -e
# =====================================================================
# REINSTALL - Backup + Uninstall + Install in one command
# Usage:
#   ./reinstall.sh --platform=existing --projectDir=my-project
#   ./reinstall.sh --defaults --platform=magento2 --projectDir=test
#   ./install.sh --reinstall --platform=existing --projectDir=my-project
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLATFORM=""
NON_INTERACTIVE=false
EXTRA_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true; EXTRA_ARGS+=(--defaults) ;;
    --platform=*) PLATFORM="${arg#*=}" ;;
    --help|-h)
      echo "Usage: ./reinstall.sh --platform=existing|magento2|openmage --projectDir=NAME [other install/uninstall flags]"
      echo "  --projectDir=NAME --repoUrl=URL --branch=BRANCH --dbPassword=PASS --keepDb --keepFiles --noBackup --backupDir=PATH"
      exit 0 ;;
    --*) EXTRA_ARGS+=("$arg") ;;
    *) EXTRA_ARGS+=("$arg") ;;
  esac
done
PROJECT_DIR=""
for a in "${EXTRA_ARGS[@]}"; do case "$a" in --projectDir=*) PROJECT_DIR="${a#*=}" ;; esac; done
if [ -z "$PROJECT_DIR" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] --reinstall needs --projectDir=NAME"; exit 1; fi
  read -p "Project directory to reinstall [my-project]: " PROJECT_DIR; PROJECT_DIR=${PROJECT_DIR:-my-project}; EXTRA_ARGS+=(--projectDir="$PROJECT_DIR")
fi
if [ -z "$PLATFORM" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then echo "[ERROR] --reinstall needs --platform=magento2|openmage|existing"; exit 1; fi
  echo "Choose platform to reinstall:"; echo "  1) magento2  2) openmage  3) existing"
  read -p "Choose [1/2/3]: " c; case "$c" in 1) PLATFORM="magento2" ;; 2) PLATFORM="openmage" ;; 3) PLATFORM="existing" ;; *) echo "Invalid"; exit 1 ;; esac
fi
if [[ ! "$PROJECT_DIR" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then echo "[ERROR] Invalid projectDir '$PROJECT_DIR' - use letters, digits, '-' and '_' only"; exit 1; fi
echo "=========================================="; echo "  REINSTALL: $PROJECT_DIR ($PLATFORM)"; echo "  Step 1: uninstall (with backup)"; echo "  Step 2: install"; echo "=========================================="
# Split args: uninstall-only flags go to uninstall.sh and must NOT reach the installers
# (they reject unknown flags like --keepDb, which used to fail the install AFTER the uninstall had run)
UNINSTALL_ARGS=(); INSTALL_ARGS=()
for a in "${EXTRA_ARGS[@]}"; do
  case "$a" in
    --keepDb|--keepFiles|--keepVhost|--keepHosts|--noBackup|--skipBackup|--backupDir=*|--removeCert) UNINSTALL_ARGS+=("$a") ;;
    --projectDir=*|--dbName=*|--dbUser=*|--dbPassword=*|--host=*|--defaults) UNINSTALL_ARGS+=("$a"); INSTALL_ARGS+=("$a") ;;
    *) INSTALL_ARGS+=("$a") ;;
  esac
done
chmod +x "$SCRIPT_DIR/uninstall.sh"
"$SCRIPT_DIR/uninstall.sh" "${UNINSTALL_ARGS[@]}"
echo ""; echo "=========================================="; echo "  Step 1 DONE — now installing"; echo "=========================================="
chmod +x "$SCRIPT_DIR/install.sh"
"$SCRIPT_DIR/install.sh" --platform="$PLATFORM" "${INSTALL_ARGS[@]}"
echo ""; echo "=========================================="; echo "REINSTALL DONE: $PROJECT_DIR ($PLATFORM)"; echo "=========================================="