# shellcheck shell=bash
# =====================================================================
# common.sh - helpers shared by the magentokit scripts.
# Sourced, not run:  source "$SCRIPT_DIR/common.sh"
# =====================================================================

# --- Input checks (names end up in paths, SQL, sed and Apache config) ---
check_project_name() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { echo "[ERROR] Invalid projectDir '$1' - use letters, digits, '-' and '_' only"; exit 1; }
}
check_db_name() {
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "[ERROR] Invalid dbName '$1' - use letters, digits, '-' and '_' only"; exit 1; }
}
check_host_name() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || { echo "[ERROR] Invalid host '$1' - use letters, digits, '.' and '-' only"; exit 1; }
}

# --- /etc/hosts: match the WHOLE host name, never a substring or regex ---
# (host is already checked by check_host_name, so '.' is the only regex character left)
_host_re() { printf '%s' "${1//./\\.}"; }
hosts_has() {
  grep -qE "^[^#]*[[:space:]]$(_host_re "$1")([[:space:]]|\$)" /etc/hosts
}
hosts_backup() {
  local bak="/etc/hosts.magentokit-$(date +%Y%m%d-%H%M%S).bak"
  sudo cp /etc/hosts "$bak" && echo "[OK] /etc/hosts backed up to $bak"
}
hosts_add() {
  if hosts_has "$1"; then echo "[SKIP] $1 already in /etc/hosts"; return 0; fi
  hosts_backup
  echo "127.0.0.1       $1" | sudo tee -a /etc/hosts > /dev/null
  echo "[OK] Added $1 to /etc/hosts"
}
# Removes only the "127.0.0.1 <host>" lines these scripts add; a host sharing a line with others is left alone.
hosts_remove() {
  local re; re=$(_host_re "$1")
  if grep -qE "^127\.0\.0\.1[[:space:]]+${re}[[:space:]]*\$" /etc/hosts; then
    hosts_backup
    sudo sed -i -E "/^127\.0\.0\.1[[:space:]]+${re}[[:space:]]*\$/d" /etc/hosts
    echo "[OK] Hosts entry removed: $1"
  else echo "[SKIP] No '127.0.0.1 $1' line in /etc/hosts"; fi
  if hosts_has "$1"; then echo "[WARN] $1 is still in /etc/hosts on a shared line - edit it by hand"; fi
  return 0
}

# --- MySQL: password goes in a private option file, not on the command line (visible in ps) ---
# Usage: mysql_login USER PASSWORD [HOST]   then: db_sql -e "..." / db_dump DBNAME
mysql_login() {
  local pass="${2//\\/\\\\}"; pass="${pass//\"/\\\"}"
  MYSQL_CNF=$(mktemp); chmod 600 "$MYSQL_CNF"
  printf '[client]\nuser="%s"\npassword="%s"\n' "$1" "$pass" > "$MYSQL_CNF"
  if [ -n "${3:-}" ] && [ "$3" != "localhost" ]; then printf 'host="%s"\n' "$3" >> "$MYSQL_CNF"; fi
  trap 'rm -f "$MYSQL_CNF"' EXIT
}
db_sql()  { sudo mysql --defaults-extra-file="$MYSQL_CNF" "$@"; }
db_dump() { sudo mysqldump --defaults-extra-file="$MYSQL_CNF" "$@"; }

# --- PHP version helpers ---
php_version() { php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;'; }
# version_ge A B  -> true if A >= B
version_ge() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$2" ]; }
# Install PHP $1 from ppa:ondrej/php and make it the CLI + Apache PHP
php_install_and_switch() {
  local v="$1" m mod
  sudo apt-get install -y software-properties-common
  sudo add-apt-repository -y ppa:ondrej/php
  sudo apt-get update -y
  sudo apt-get install -y "php$v" "libapache2-mod-php$v"
  sudo update-alternatives --set php "/usr/bin/php$v" || true
  # a2dismod takes module names, not patterns: disable every other enabled phpX.Y module one by one
  for m in /etc/apache2/mods-enabled/php*.load; do
    [ -e "$m" ] || continue
    mod=$(basename "$m" .load)
    if [ "$mod" != "php$v" ]; then sudo a2dismod -q "$mod"; fi
  done
  sudo a2enmod -q "php$v"
}
