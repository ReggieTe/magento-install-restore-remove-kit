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
# Install PHP $1 from ppa:ondrej/php and make it the CLI PHP (+ Apache module, or PHP-FPM for Nginx).
# Call choose_webserver first.
php_install_and_switch() {
  local v="$1" m mod
  sudo apt-get install -y software-properties-common
  sudo add-apt-repository -y ppa:ondrej/php
  sudo apt-get update -y
  sudo apt-get install -y "php$v"
  sudo update-alternatives --set php "/usr/bin/php$v" || true
  if [ "${WEBSERVER:-apache}" = nginx ]; then
    sudo apt-get install -y "php$v-fpm"   # sites point at /run/php/php$v-fpm.sock (see site_write)
    return 0
  fi
  sudo apt-get install -y "libapache2-mod-php$v"
  # a2dismod takes module names, not patterns: disable every other enabled phpX.Y module one by one
  for m in /etc/apache2/mods-enabled/php*.load; do
    [ -e "$m" ] || continue
    mod=$(basename "$m" .load)
    if [ "$mod" != "php$v" ]; then sudo a2dismod -q "$mod"; fi
  done
  sudo a2enmod -q "php$v"
}

# =====================================================================
# Web server: Apache (mod_php) or Nginx (PHP-FPM)
# Sites are named after the project: /etc/apache2/sites-available/<project>.conf
#                                 or /etc/nginx/sites-available/<project>.conf
# =====================================================================
_have() { command -v "$1" >/dev/null 2>&1 || [ -x "/usr/sbin/$1" ]; }
# choose_webserver apache|nginx|auto  -> sets WEBSERVER. auto = the one running, else the one installed, else apache.
choose_webserver() {
  case "${1:-auto}" in
    apache|nginx) WEBSERVER="$1" ;;
    auto|"")
      if systemctl is-active --quiet apache2 2>/dev/null; then WEBSERVER=apache
      elif systemctl is-active --quiet nginx 2>/dev/null; then WEBSERVER=nginx
      elif _have apache2; then WEBSERVER=apache
      elif _have nginx; then WEBSERVER=nginx
      else WEBSERVER=apache; fi ;;
    *) echo "[ERROR] --webServer must be apache, nginx or auto (got '$1')"; exit 1 ;;
  esac
  echo "[INFO] Web server: $WEBSERVER"
}
# Both servers want port 80: refuse to set up one while the other is running.
check_webserver_conflict() {
  local other=nginx otherFlag=nginx; [ "$WEBSERVER" = nginx ] && { other=apache2; otherFlag=apache; }
  if systemctl is-active --quiet "$other" 2>/dev/null; then
    echo "[ERROR] $other is running and holds port 80, but this install uses $WEBSERVER."
    echo "        Use --webServer=$otherFlag, or stop it first: sudo systemctl disable --now $other"
    exit 1
  fi
}
# webserver_setup PHPVERSION - install/start the web server and what it needs to run PHP
webserver_setup() {
  local v="$1"
  if [ "$WEBSERVER" = nginx ]; then
    if _have nginx; then echo "[SKIP] nginx already installed"; else echo "[INSTALL] nginx"; sudo apt-get install -y nginx; fi
    if dpkg -s "php$v-fpm" >/dev/null 2>&1; then echo "[SKIP] php$v-fpm already installed"; else echo "[INSTALL] php$v-fpm"; sudo apt-get install -y "php$v-fpm"; fi
    sudo systemctl enable "php$v-fpm" nginx; sudo systemctl start "php$v-fpm" nginx
  else
    if _have apache2; then echo "[SKIP] apache2 already installed"; else echo "[INSTALL] apache2"; sudo apt-get install -y apache2; fi
    if ! dpkg -s "libapache2-mod-php$v" >/dev/null 2>&1; then echo "[INSTALL] libapache2-mod-php$v"; sudo apt-get install -y "libapache2-mod-php$v"; fi
    sudo a2enmod -q rewrite
    sudo systemctl enable apache2; sudo systemctl start apache2
  fi
}
# Each Magento 2 Nginx site gets its OWN PHP-FPM version. Magento's nginx.conf.sample hard-codes
# "fastcgi_pass fastcgi_backend;", and an upstream name is global in nginx, so each site gets:
#   - upstream fastcgi_backend_<project>  -> /run/php/php<ver>-fpm.sock   (defined in the site file)
#   - its own copy of the sample, /etc/nginx/magentokit/<project>.nginx.conf.sample, pointing at that upstream
# The copy also means the Nginx config no longer depends on the project's files being present.
NGINX_KIT_DIR=/etc/nginx/magentokit
nginx_m2_sample() {
  local project="$1" root="$2" src="$1" dst="$NGINX_KIT_DIR/$1.nginx.conf.sample"
  src="$root/nginx.conf.sample"
  [ -f "$src" ] || src="$root/vendor/magento/magento2-base/nginx.conf.sample"
  [ -f "$src" ] || { echo "[ERROR] nginx.conf.sample not found in $root or $root/vendor/magento/magento2-base"; return 1; }
  sudo mkdir -p "$NGINX_KIT_DIR"
  sed -E "s/(fastcgi_pass[[:space:]]+)fastcgi_backend;/\1fastcgi_backend_$project;/" "$src" | sudo tee "$dst" > /dev/null
  if ! grep -q "fastcgi_backend_$project;" "$dst" || grep -qE "fastcgi_pass[[:space:]]+fastcgi_backend;" "$dst"; then
    echo "[ERROR] Could not point $dst at fastcgi_backend_$project (unexpected nginx.conf.sample format)"; return 1
  fi
  echo "[OK] $dst (from ${src#$root/}) -> fastcgi_backend_$project"
}
site_file() { if [ "$WEBSERVER" = nginx ]; then echo "/etc/nginx/sites-available/$1.conf"; else echo "/etc/apache2/sites-available/$1.conf"; fi; }
# Test the config and reload. Returns non-zero (and leaves the server untouched) if the test fails.
webserver_reload() {
  if [ "$WEBSERVER" = nginx ]; then sudo nginx -t && sudo systemctl reload nginx
  else sudo apache2ctl configtest && sudo systemctl reload apache2; fi
}
# site_enable PROJECT - enable the site; if the config test fails, disable it again so the server keeps running
site_enable() {
  local project="$1"
  if [ "$WEBSERVER" = nginx ]; then sudo ln -sf "/etc/nginx/sites-available/$project.conf" "/etc/nginx/sites-enabled/$project.conf"
  else sudo a2ensite -q "$project.conf"; fi
  if webserver_reload; then echo "[OK] $WEBSERVER site enabled: $project"; return 0; fi
  echo "[ERROR] $WEBSERVER config test failed - site '$project' disabled again, check $(site_file "$project")"
  if [ "$WEBSERVER" = nginx ]; then sudo rm -f "/etc/nginx/sites-enabled/$project.conf"; else sudo a2dissite -q "$project.conf"; fi
  return 1
}
# site_write m2|om PROJECT HOST WEBROOT PHPVERSION
#   m2 = Magento 2 (web root is <project>/pub), om = OpenMage / Magento 1 (web root is the project root)
site_write() {
  local kind="$1" project="$2" host="$3" root="$4" v="$5" f
  f=$(site_file "$project")
  if [ "$WEBSERVER" = nginx ] && [ "$kind" = m2 ]; then
    nginx_m2_sample "$project" "$root" || return 1
    sudo tee "$f" > /dev/null <<EOF
# managed by magentokit - Magento 2 ($project), PHP $v
# Regenerate after upgrading Magento (new nginx.conf.sample) or to change this site's PHP:
#   ./site.sh --projectDir=$project [--php=8.2]
upstream fastcgi_backend_$project {
    server unix:/run/php/php$v-fpm.sock;
}
server {
    listen 80;
    server_name $host;
    set \$MAGE_ROOT $root;
    set \$MAGE_DEBUG_SHOW_ARGS 0;
    access_log /var/log/nginx/$project.access.log;
    error_log /var/log/nginx/$project.error.log;
    include $NGINX_KIT_DIR/$project.nginx.conf.sample;
}
EOF
  elif [ "$WEBSERVER" = nginx ]; then
    sudo tee "$f" > /dev/null <<EOF
# managed by magentokit - OpenMage / Magento 1 ($project), PHP $v
server {
    listen 80;
    server_name $host;
    root $root;
    index index.php;
    client_max_body_size 64m;
    access_log /var/log/nginx/$project.access.log;
    error_log /var/log/nginx/$project.error.log;

    # Never serve code, config, logs or VCS files
    location ^~ /app/                { deny all; }
    location ^~ /includes/           { deny all; }
    location ^~ /lib/                { deny all; }
    location ^~ /media/downloadable/ { deny all; }
    location ^~ /pkginfo/            { deny all; }
    location ^~ /report/config.xml   { deny all; }
    location ^~ /shell/              { deny all; }
    location ^~ /var/                { deny all; }
    location ^~ /vendor/             { deny all; }
    location ~ /\\.                   { deny all; }

    location / {
        try_files \$uri \$uri/ @handler;
        expires 30d;
    }
    location @handler { rewrite / /index.php; }
    location ~ \\.php/ { rewrite ^(.*\\.php)/ \$1 last; }
    location ~ \\.php\$ {
        if (!-e \$request_filename) { rewrite / /index.php last; }
        expires off;
        fastcgi_pass unix:/run/php/php$v-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param MAGE_RUN_CODE default;
        fastcgi_param MAGE_RUN_TYPE store;
        fastcgi_read_timeout 600;
        include fastcgi_params;
    }
}
EOF
  else
    local docroot="$root/pub"; [ "$kind" = om ] && docroot="$root"
    sudo tee "$f" > /dev/null <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot $docroot
    ServerName $host
    <Directory $root>
        Options FollowSymlinks
        AllowOverride All
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
EOF
  fi
  echo "[OK] $WEBSERVER site written: $f"
  site_enable "$project"
}
# site_kind WEBROOT -> m2 or om (what kind of project the files are)
site_kind() { if [ -f "$1/bin/magento" ] || [ -f "$1/pub/index.php" ]; then echo m2; else echo om; fi; }
# site_config_server FILE -> apache or nginx (what a saved site config is written for)
site_config_server() { if grep -q '<VirtualHost' "$1" 2>/dev/null; then echo apache; else echo nginx; fi; }
# site_existing PROJECT -> paths of any Apache/Nginx site config for the project
site_existing() {
  local f
  for f in "/etc/apache2/sites-available/$1.conf" "/etc/nginx/sites-available/$1.conf"; do [ -f "$f" ] && echo "$f"; done
  return 0
}
# site_remove PROJECT - disable and delete the project's site on BOTH servers (whichever exist)
site_remove() {
  local project="$1" removed=false
  if [ -f "/etc/apache2/sites-available/$project.conf" ] || [ -e "/etc/apache2/sites-enabled/$project.conf" ]; then
    sudo a2dissite -q "$project.conf" 2>/dev/null || true
    sudo rm -f "/etc/apache2/sites-available/$project.conf" "/etc/apache2/sites-enabled/$project.conf"
    sudo systemctl reload apache2 2>/dev/null || true; echo "[OK] Apache site removed: $project"; removed=true
  fi
  if [ -f "/etc/nginx/sites-available/$project.conf" ] || [ -e "/etc/nginx/sites-enabled/$project.conf" ]; then
    sudo rm -f "/etc/nginx/sites-enabled/$project.conf" "/etc/nginx/sites-available/$project.conf" "$NGINX_KIT_DIR/$project.nginx.conf.sample"
    { sudo nginx -t 2>/dev/null && sudo systemctl reload nginx; } || true; echo "[OK] Nginx site removed: $project"; removed=true
  fi
  [ "$removed" = true ] || echo "[SKIP] No Apache/Nginx site found for $project"
  return 0
}
