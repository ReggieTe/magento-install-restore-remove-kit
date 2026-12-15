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
# --- HTTPS (Let's Encrypt, webroot challenge) ---
# Every site serves /.well-known/acme-challenge/ from ACME_ROOT over plain HTTP, so certbot can issue and renew
# without touching the site config. site_write switches a site to HTTPS whenever a certificate for its host exists.
ACME_ROOT=/var/www/letsencrypt
LE_LIVE=/etc/letsencrypt/live
ssl_cert_exists() { sudo test -f "$LE_LIVE/$1/fullchain.pem" && sudo test -f "$LE_LIVE/$1/privkey.pem"; }

# site_write m2|om PROJECT HOST WEBROOT PHPVERSION
#   m2 = Magento 2 (web root is <project>/pub), om = OpenMage / Magento 1 (web root is the project root)
#   HTTPS + redirect from HTTP when $LE_LIVE/HOST has a certificate, else HTTP only.
site_write() {
  local kind="$1" project="$2" host="$3" root="$4" v="$5" f body ssl=false
  f=$(site_file "$project")
  ssl_cert_exists "$host" && ssl=true
  sudo mkdir -p "$ACME_ROOT"
  if [ "$WEBSERVER" = nginx ]; then
    if [ "$kind" = m2 ]; then
      nginx_m2_sample "$project" "$root" || return 1
      body="    set \$MAGE_ROOT $root;
    set \$MAGE_DEBUG_SHOW_ARGS 0;
    access_log /var/log/nginx/$project.access.log;
    error_log /var/log/nginx/$project.error.log;
    include $NGINX_KIT_DIR/$project.nginx.conf.sample;"
    else
      body="    root $root;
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
    }"
    fi
    {
      echo "# managed by magentokit - $([ "$kind" = m2 ] && echo "Magento 2" || echo "OpenMage / Magento 1") ($project), PHP $v$([ "$ssl" = true ] && echo ", HTTPS")"
      echo "# Regenerate after upgrading Magento (new nginx.conf.sample) or to change this site's PHP:"
      echo "#   ./site.sh --projectDir=$project --host=$host [--php=8.2]"
      if [ "$kind" = m2 ]; then printf 'upstream fastcgi_backend_%s {\n    server unix:/run/php/php%s-fpm.sock;\n}\n' "$project" "$v"; fi
      echo "server {"
      echo "    listen 80;"
      echo "    server_name $host;"
      echo "    location ^~ /.well-known/acme-challenge/ { root $ACME_ROOT; default_type text/plain; }"
      if [ "$ssl" = true ]; then
        echo "    location / { return 301 https://\$host\$request_uri; }"
        echo "}"
        echo "server {"
        echo "    listen 443 ssl http2;"
        echo "    server_name $host;"
        echo "    ssl_certificate $LE_LIVE/$host/fullchain.pem;"
        echo "    ssl_certificate_key $LE_LIVE/$host/privkey.pem;"
        echo "    ssl_protocols TLSv1.2 TLSv1.3;"
      fi
      echo "$body"
      echo "}"
    } | sudo tee "$f" > /dev/null
  else
    local docroot="$root/pub"; [ "$kind" = om ] && docroot="$root"
    body="    ServerAdmin webmaster@localhost
    DocumentRoot $docroot
    ServerName $host
    <Directory $root>
        Options FollowSymlinks
        AllowOverride All
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined"
    local acme="    Alias /.well-known/acme-challenge/ $ACME_ROOT/.well-known/acme-challenge/
    <Directory $ACME_ROOT>
        Require all granted
    </Directory>"
    if [ "$ssl" = true ]; then sudo a2enmod -q ssl rewrite >/dev/null; fi
    {
      echo "# managed by magentokit - $([ "$kind" = m2 ] && echo "Magento 2" || echo "OpenMage / Magento 1") ($project)$([ "$ssl" = true ] && echo ", HTTPS")"
      echo "# Regenerate: ./site.sh --projectDir=$project --host=$host"
      echo "<VirtualHost *:80>"
      if [ "$ssl" = true ]; then
        echo "    ServerName $host"
        echo "$acme"
        echo "    RewriteEngine On"
        echo "    RewriteCond %{REQUEST_URI} !^/\.well-known/acme-challenge/"
        echo "    RewriteRule ^ https://$host%{REQUEST_URI} [R=301,L]"
        echo "</VirtualHost>"
        echo "<VirtualHost *:443>"
        echo "$body"
        echo "    SSLEngine on"
        echo "    SSLCertificateFile $LE_LIVE/$host/fullchain.pem"
        echo "    SSLCertificateKeyFile $LE_LIVE/$host/privkey.pem"
        echo "    SSLProtocol -all +TLSv1.2 +TLSv1.3"
      else
        echo "$acme"
        echo "$body"
      fi
      echo "</VirtualHost>"
    } | sudo tee "$f" > /dev/null
  fi
  echo "[OK] $WEBSERVER site written: $f$([ "$ssl" = true ] && echo " (HTTPS, certificate for $host)")"
  site_enable "$project"
}
# ssl_issue HOST EMAIL [staging] - Let's Encrypt certificate via the webroot challenge.
# The site for HOST must already be enabled (site_write serves the challenge path); rewrite it afterwards.
# ssl_validate HOST EMAIL - can Let's Encrypt issue for this? (checked before any long install step)
ssl_validate() {
  local host="$1" email="$2"
  if [[ ! "$host" == *.* ]] || [[ "$host" =~ \.(local|localhost|test|example|invalid|internal|lan|home)$ ]] || [[ "$host" =~ ^[0-9.]+$ ]]; then
    echo "[ERROR] Let's Encrypt needs a public domain name that points at this server (got '$host'). Use --host=shop.example.com"; return 1
  fi
  if [[ ! "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || [[ "$email" =~ @(your-domain\.com|example\.(com|org|net))$ ]]; then
    echo "[ERROR] Let's Encrypt needs a real email for expiry notices (got '$email'). Use --sslEmail=you@yourdomain"; return 1
  fi
}
ssl_issue() {
  local host="$1" email="$2" staging="${3:-}" hook extra=()
  ssl_validate "$host" "$email" || return 1
  if ssl_cert_exists "$host"; then echo "[SKIP] Certificate for $host already exists (renewed automatically by certbot.timer)"; return 0; fi
  command -v certbot >/dev/null 2>&1 || { echo "[INSTALL] certbot"; sudo apt-get install -y certbot; }
  sudo mkdir -p "$ACME_ROOT"
  if [ "$WEBSERVER" = nginx ]; then hook="systemctl reload nginx"; else hook="systemctl reload apache2"; fi
  [ "$staging" = staging ] && extra=(--test-cert)
  echo "[SSL] Requesting a certificate for $host (http://$host/.well-known/acme-challenge/ must reach this server)"
  if ! sudo certbot certonly --webroot -w "$ACME_ROOT" -d "$host" --cert-name "$host" \
       --non-interactive --agree-tos -m "$email" --keep-until-expiring --deploy-hook "$hook" "${extra[@]}"; then
    echo "[ERROR] certbot could not get a certificate for $host. Check that DNS for $host points at this server"
    echo "        and that port 80 is open. Details: /var/log/letsencrypt/letsencrypt.log"
    return 1
  fi
  sudo systemctl enable --now certbot.timer 2>/dev/null || true
  echo "[OK] Certificate for $host in $LE_LIVE/$host (auto-renewal: certbot.timer)"
}
# ssl_remove HOST - delete the project's certificate (uninstall)
ssl_remove() {
  command -v certbot >/dev/null 2>&1 || return 0
  if sudo test -d "/etc/letsencrypt/renewal" && sudo test -f "/etc/letsencrypt/renewal/$1.conf"; then
    sudo certbot delete --cert-name "$1" --non-interactive >/dev/null 2>&1 && echo "[OK] Let's Encrypt certificate for $1 deleted"
  fi
  return 0
}
# magento_use_https WEBROOT HOST - default store base URLs on https, HTTPS for storefront and admin
magento_use_https() {
  ( cd "$1" && sudo -u www-data php bin/magento setup:store-config:set --base-url="https://$2/" --base-url-secure="https://$2/" --use-secure=1 --use-secure-admin=1 \
      && sudo -u www-data php bin/magento cache:flush ) && echo "[OK] Magento base URLs: https://$2/"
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

# =====================================================================
# Production services (Magento 2):
#   Redis or Valkey -> default cache, full-page cache and sessions (one server, three DB numbers)
#   RabbitMQ        -> message queues (one vhost + user per project)
# Callers define get_val / get_yn / OVERRIDES and set projectDir + production before services_read_options.
# =====================================================================
_is_local() { case "$1" in localhost|127.0.0.1|::1) return 0 ;; *) return 1 ;; esac; }
tcp_open() { timeout 3 bash -c 'exec 3<>"/dev/tcp/$0/$1"' "$1" "$2" 2>/dev/null; }
random_secret() { head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
# kv_cli -> valkey-cli or redis-cli, whichever is installed (empty if neither)
kv_cli() { if command -v valkey-cli >/dev/null 2>&1; then echo valkey-cli; elif command -v redis-cli >/dev/null 2>&1; then echo redis-cli; fi; }
# kv_cmd HOST PORT PASSWORD CMD... -> run one command against Redis/Valkey (password via env, not argv)
kv_cmd() {
  local h="$1" p="$2" pw="$3" cli; shift 3; cli=$(kv_cli)
  [ -n "$cli" ] || return 1
  if [ -n "$pw" ]; then REDISCLI_AUTH="$pw" VALKEYCLI_AUTH="$pw" timeout 5 "$cli" -h "$h" -p "$p" "$@" 2>/dev/null
  else timeout 5 "$cli" -h "$h" -p "$p" "$@" 2>/dev/null; fi
}
# kv_ping HOST PORT [PASSWORD] -> true if a Redis/Valkey server answers PONG (works without redis-cli too)
kv_ping() {
  local r
  if [ -n "$(kv_cli)" ]; then r=$(kv_cmd "$1" "$2" "${3:-}" ping) || return 1
  else
    r=$(KV_PW="${3:-}" timeout 3 bash -c 'exec 3<>"/dev/tcp/$0/$1" || exit 1
      if [ -n "$KV_PW" ]; then LC_ALL=C; printf "*2\r\n\$4\r\nAUTH\r\n\$%d\r\n%s\r\n" "${#KV_PW}" "$KV_PW" >&3; read -r _ <&3; fi
      printf "PING\r\n" >&3; read -r l <&3; printf "%s" "$l"' "$1" "$2" 2>/dev/null) || return 1
  fi
  [[ "$r" == *PONG* ]]
}

# services_read_options: --cacheServer, --redis*, --rabbitmq, --amqp* (defaults depend on $production)
# services_read_options [on] - "on" makes Redis + RabbitMQ the default even without --production
services_read_options() {
  local defCache=none defMq=n
  if [ "$production" = true ] || [ "${1:-}" = on ]; then defCache=redis; defMq=y; fi
  get_val "cacheServer" "$defCache" "Cache + session server: redis, valkey or none"
  case "$cacheServer" in redis|valkey|none) ;; *) echo "[ERROR] --cacheServer must be redis, valkey or none (got '$cacheServer')"; exit 1 ;; esac
  redisHost="${OVERRIDES[redisHost]:-127.0.0.1}"; redisPort="${OVERRIDES[redisPort]:-6379}"; redisPassword="${OVERRIDES[redisPassword]:-}"
  redisCacheDb="${OVERRIDES[redisCacheDb]:-0}"; redisPageDb="${OVERRIDES[redisPageDb]:-1}"; redisSessionDb="${OVERRIDES[redisSessionDb]:-2}"
  redisMaxMemory="${OVERRIDES[redisMaxMemory]:-}"
  [[ "$redisPort" =~ ^[0-9]+$ ]] || { echo "[ERROR] Invalid --redisPort '$redisPort'"; exit 1; }
  check_host_name "$redisHost"
  # Sessions get their own instance in production when Redis is local: cache may be evicted, sessions never.
  redisSessionHost="${OVERRIDES[redisSessionHost]:-$redisHost}"
  if [ -n "${OVERRIDES[redisSessionPort]}" ]; then redisSessionPort="${OVERRIDES[redisSessionPort]}"
  elif { [ "$production" = true ] || [ "${1:-}" = on ]; } && _is_local "$redisHost" && [ "$redisSessionHost" = "$redisHost" ]; then redisSessionPort=6380
  else redisSessionPort="$redisPort"; fi
  [[ "$redisSessionPort" =~ ^[0-9]+$ ]] || { echo "[ERROR] Invalid --redisSessionPort '$redisSessionPort'"; exit 1; }
  check_host_name "$redisSessionHost"
  local d
  for d in "$redisCacheDb" "$redisPageDb" "$redisSessionDb"; do [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -le 15 ] || { echo "[ERROR] Redis DB numbers must be 0-15 (got '$d')"; exit 1; }; done
  if [ -n "$redisMaxMemory" ] && [[ ! "$redisMaxMemory" =~ ^[0-9]+(mb|gb)$ ]]; then echo "[ERROR] --redisMaxMemory must look like 512mb or 2gb"; exit 1; fi
  if [ "$cacheServer" != none ]; then
    if [ "$redisCacheDb" = "$redisPageDb" ]; then echo "[ERROR] --redisCacheDb and --redisPageDb must differ (cache:flush empties the whole DB)"; exit 1; fi
    if [ "$(redis_sessions_separate && echo y)" != y ] && { [ "$redisSessionDb" = "$redisCacheDb" ] || [ "$redisSessionDb" = "$redisPageDb" ]; }; then
      echo "[ERROR] --redisSessionDb must differ from the cache DBs when sessions share the cache server"; exit 1
    fi
  fi
  get_yn "rabbitmq" "$defMq" "Use RabbitMQ for message queues?"
  amqpHost="${OVERRIDES[amqpHost]:-localhost}"; amqpPort="${OVERRIDES[amqpPort]:-5672}"
  amqpVhost="${OVERRIDES[amqpVhost]:-$projectDir}"; amqpUser="${OVERRIDES[amqpUser]:-$projectDir}"; amqpPassword="${OVERRIDES[amqpPassword]:-}"
  [[ "$amqpPort" =~ ^[0-9]+$ ]] || { echo "[ERROR] Invalid --amqpPort '$amqpPort'"; exit 1; }
  [[ "$amqpVhost" =~ ^/?[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { echo "[ERROR] Invalid --amqpVhost '$amqpVhost'"; exit 1; }
  [[ "$amqpUser" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { echo "[ERROR] Invalid --amqpUser '$amqpUser'"; exit 1; }
  if [ "$rabbitmq" = true ] && [ "$amqpUser" = guest ]; then echo "[ERROR] Don't use the RabbitMQ 'guest' user - pick another --amqpUser"; exit 1; fi
  check_host_name "$amqpHost"
}
redis_sessions_separate() { [ "$redisSessionHost:$redisSessionPort" != "$redisHost:$redisPort" ]; }
services_summary() {
  if [ "$cacheServer" = none ]; then echo "Cache/session: files + DB (no Redis/Valkey)"
  else
    echo "Cache        : $cacheServer @ $redisHost:$redisPort (cache db $redisCacheDb, page db $redisPageDb)"
    echo "Sessions     : $cacheServer @ $redisSessionHost:$redisSessionPort (db $redisSessionDb)$(redis_sessions_separate && echo ", own instance" || echo ", shared with the cache")"
  fi
  if [ "$rabbitmq" = true ]; then echo "Queues       : RabbitMQ @ $amqpHost:$amqpPort (vhost $amqpVhost, user $amqpUser)"; else echo "Queues       : MySQL (no RabbitMQ)"; fi
}

# RAM-based defaults: cache = RAM/4 (256 MB - 4 GB), sessions = RAM/16 (128 MB - 1 GB)
_ram_mb() { awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo; }
_clamp() { local v="$1"; [ "$v" -lt "$2" ] && v="$2"; [ "$v" -gt "$3" ] && v="$3"; echo "$v"; }
kv_conf_dir() { if [ "$1" = valkey ]; then echo /etc/valkey; else echo /etc/redis; fi; }
# kv_tune_cache redis|valkey MAXMEMORY - main instance as a pure cache: bounded memory, LRU eviction, no disk snapshots.
# Only called when the kit installed the server itself (an existing server may be shared with other apps).
kv_tune_cache() {
  local kind="$1" mem="$2" conf
  conf="$(kv_conf_dir "$kind")/$kind.conf"
  sudo test -f "$conf" || { echo "[WARN] $conf not found - set maxmemory / maxmemory-policy by hand"; return 0; }
  sudo sed -i '/^# magentokit start/,/^# magentokit end/d' "$conf"
  printf '%s\n' "# magentokit start - Magento cache: evict least-recently-used keys when full, no snapshots" \
    "maxmemory $mem" "maxmemory-policy allkeys-lru" 'save ""' "appendonly no" "# magentokit end" | sudo tee -a "$conf" > /dev/null
  sudo systemctl restart "$kind-server"
  echo "[OK] $kind cache instance: maxmemory $mem, allkeys-lru, no persistence ($conf)"
}
# kv_sessions_instance redis|valkey PORT [PASSWORD] - a second, local instance just for sessions:
# never evicts (noeviction), snapshots to disk so a restart keeps people logged in / carts.
kv_sessions_instance() {
  local kind="$1" port="$2" pw="${3:-}" dir conf unit user bin mem i
  dir=$(kv_conf_dir "$kind"); conf="$dir/magentokit-sessions.conf"; unit="magentokit-$kind-sessions"
  user="$kind"; bin="/usr/bin/$kind-server"
  if [ ! -x "$bin" ]; then echo "[INSTALL] $kind-server (for the sessions instance)"; sudo apt-get install -y "$kind-server" || return 1; fi
  id "$user" >/dev/null 2>&1 || { echo "[ERROR] user '$user' missing (should come with $kind-server)"; return 1; }
  mem="$(_clamp $(( $(_ram_mb) / 16 )) 128 1024)mb"
  sudo mkdir -p "$dir" "/var/lib/$unit"; sudo chown "$user:$user" "/var/lib/$unit"; sudo chmod 750 "/var/lib/$unit"
  {
    echo "# magentokit: $kind instance for Magento sessions - never evicts, snapshots to disk"
    echo "port $port"; echo "bind 127.0.0.1"; echo "protected-mode yes"; echo "daemonize no"; echo 'logfile ""'
    echo "dir /var/lib/$unit"; echo "dbfilename sessions.rdb"; echo "save 300 10"; echo "appendonly no"
    echo "databases 16"; echo "maxmemory $mem"; echo "maxmemory-policy noeviction"
    if [ -n "$pw" ]; then echo "requirepass \"${pw//\"/\\\"}\""; fi
  } | sudo tee "$conf" > /dev/null
  sudo chown "root:$user" "$conf"; sudo chmod 640 "$conf"
  sudo tee "/etc/systemd/system/$unit.service" > /dev/null <<UNIT
[Unit]
Description=$kind for Magento sessions (magentokit, port $port)
After=network.target

[Service]
User=$user
Group=$user
ExecStart=$bin $conf
Restart=always
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT
  sudo systemctl daemon-reload; sudo systemctl enable "$unit"; sudo systemctl restart "$unit"
  for i in $(seq 1 15); do kv_ping 127.0.0.1 "$port" "$pw" && break; sleep 1; done
  kv_ping 127.0.0.1 "$port" "$pw" || { echo "[ERROR] $unit does not answer on port $port - check: sudo journalctl -u $unit"; return 1; }
  echo "[OK] $unit on 127.0.0.1:$port (maxmemory $mem, noeviction, snapshots in /var/lib/$unit)"
}

# cache_server_setup redis|valkey HOST PORT [PASSWORD] [cache|sessions] [tune]
#   cache:    local port 6379 = the distro package's service (installed if missing)
#   sessions: a local port other than 6379 = kv_sessions_instance
#   tune:     the kit installed the cache server just now and sessions live elsewhere -> kv_tune_cache
cache_server_setup() {
  local kind="$1" h="$2" p="$3" pw="${4:-}" role="${5:-cache}" tune="${6:-}" pkg i installedNow=false
  pkg="$kind-server"
  if kv_ping "$h" "$p" "$pw"; then
    echo "[SKIP] A Redis-compatible server already answers on $h:$p - using it as is"
    if [ "$kind" = valkey ] && [ -n "$(kv_cli)" ] && ! kv_cmd "$h" "$p" "$pw" info server | grep -q '^valkey_version'; then
      echo "[WARN] You asked for Valkey, but the server on $h:$p is Redis - Magento works with either"
    fi
    return 0
  fi
  if ! _is_local "$h"; then echo "[ERROR] Nothing answers on $h:$p (remote $kind host - install it there, or check --redisHost/--redisPort/--redisPassword)"; exit 1; fi
  if [ "$p" != 6379 ]; then
    if [ "$role" = sessions ]; then kv_sessions_instance "$kind" "$p" "$pw" || exit 1; return 0; fi
    echo "[ERROR] Nothing answers on $h:$p. The local $pkg service listens on 6379 - drop --redisPort or set that port up yourself"; exit 1
  fi
  if dpkg -s "$pkg" >/dev/null 2>&1; then echo "[SKIP] $pkg already installed";
  elif ! apt-cache show "$pkg" >/dev/null 2>&1; then
    echo "[ERROR] $pkg is not in this machine's apt sources."
    if [ "$kind" = valkey ]; then echo "        Valkey is packaged in Debian 13+ and Ubuntu 24.10+. Use --cacheServer=redis, or install Valkey yourself and re-run (a server answering on $h:$p is used as-is)."; fi
    exit 1
  else echo "[INSTALL] $pkg"; sudo apt-get install -y "$pkg"; installedNow=true; fi
  if [ -n "$pw" ]; then echo "[WARN] --redisPassword is not set on the local $pkg by the kit: add 'requirepass' to $(kv_conf_dir "$kind")/$kind.conf yourself"; fi
  sudo systemctl enable "$pkg"; sudo systemctl start "$pkg"
  for i in $(seq 1 15); do kv_ping "$h" "$p" "$pw" && break; sleep 1; done
  kv_ping "$h" "$p" "$pw" || { echo "[ERROR] $pkg is installed but does not answer on $h:$p - check: sudo systemctl status $pkg"; exit 1; }
  echo "[OK] $kind running on $h:$p"
  if [ "$installedNow" = true ] && [ "$tune" = tune ]; then
    kv_tune_cache "$kind" "${redisMaxMemory:-$(_clamp $(( $(_ram_mb) / 4 )) 256 4096)mb}"
  fi
}

# rabbitmq_setup HOST PORT VHOST USER PASSWORD - local: install, create vhost + user; remote: check the port
rabbitmq_setup() {
  local h="$1" p="$2" vhost="$3" user="$4" pw="$5" i
  if [ -z "$user" ] || [ "$user" = guest ]; then echo "[ERROR] RabbitMQ user '${user:-<empty>}' - refusing to create or change it (use a dedicated user)"; return 1; fi
  if ! _is_local "$h"; then
    tcp_open "$h" "$p" || { echo "[ERROR] RabbitMQ not reachable on $h:$p"; exit 1; }
    echo "[OK] RabbitMQ reachable on $h:$p (remote: vhost '$vhost' and user '$user' must already exist there)"; return 0
  fi
  if dpkg -s rabbitmq-server >/dev/null 2>&1; then echo "[SKIP] rabbitmq-server already installed"; else echo "[INSTALL] rabbitmq-server"; sudo apt-get install -y rabbitmq-server; fi
  sudo systemctl enable rabbitmq-server; sudo systemctl start rabbitmq-server
  for i in $(seq 1 30); do sudo rabbitmqctl -q status >/dev/null 2>&1 && break; sleep 2; done
  sudo rabbitmqctl -q status >/dev/null 2>&1 || { echo "[ERROR] rabbitmq-server did not start - check: sudo systemctl status rabbitmq-server"; exit 1; }
  if sudo rabbitmqctl -q list_vhosts name | grep -qxF -- "$vhost"; then echo "[SKIP] RabbitMQ vhost $vhost exists"; else sudo rabbitmqctl -q add_vhost "$vhost"; echo "[OK] RabbitMQ vhost $vhost created"; fi
  if sudo rabbitmqctl -q list_users | awk '{print $1}' | grep -qxF -- "$user"; then sudo rabbitmqctl -q change_password "$user" "$pw" >/dev/null; echo "[OK] RabbitMQ user $user: password set";
  else sudo rabbitmqctl -q add_user "$user" "$pw" >/dev/null; echo "[OK] RabbitMQ user $user created"; fi
  sudo rabbitmqctl -q set_permissions -p "$vhost" "$user" ".*" ".*" ".*"
  echo "[OK] RabbitMQ: $user has full access to vhost $vhost only"
}
# rabbitmq_remove VHOST USER - used by uninstall.sh; never touches the default vhost or guest
rabbitmq_remove() {
  local vhost="$1" user="$2"
  command -v rabbitmqctl >/dev/null 2>&1 || [ -x /usr/sbin/rabbitmqctl ] || return 0
  if [ -n "$vhost" ] && [ "$vhost" != "/" ] && sudo rabbitmqctl -q list_vhosts name 2>/dev/null | grep -qxF -- "$vhost"; then
    sudo rabbitmqctl -q delete_vhost "$vhost" && echo "[OK] RabbitMQ vhost $vhost deleted (with its queues)"
  fi
  if [ -n "$user" ] && [ "$user" != guest ] && sudo rabbitmqctl -q list_users 2>/dev/null | awk '{print $1}' | grep -qxF -- "$user"; then
    sudo rabbitmqctl -q delete_user "$user" && echo "[OK] RabbitMQ user $user deleted"
  fi
  return 0
}

# services_setup - install/check what services_read_options chose. Needs $PHP_WANTED for the sockets extension.
services_setup() {
  if [ "$cacheServer" != none ]; then
    if redis_sessions_separate; then
      cache_server_setup "$cacheServer" "$redisHost" "$redisPort" "$redisPassword" cache tune
      cache_server_setup "$cacheServer" "$redisSessionHost" "$redisSessionPort" "$redisPassword" sessions
    else
      cache_server_setup "$cacheServer" "$redisHost" "$redisPort" "$redisPassword" cache
    fi
  fi
  if [ "$rabbitmq" = true ]; then
    # Re-run: keep the password env.php already has for this user, else make one
    if [ -z "$amqpPassword" ] && [ -n "${webRoot:-}" ] && [ -f "$webRoot/app/etc/env.php" ] && [ "$(env_get "$webRoot" queue/amqp/user)" = "$amqpUser" ]; then
      amqpPassword=$(env_get "$webRoot" queue/amqp/password || true)
    fi
    [ -n "$amqpPassword" ] || amqpPassword=$(random_secret)
    # php-amqplib (Magento's AMQP client) needs ext-sockets
    php -m | grep -qi '^sockets$' || { echo "[INSTALL] php$PHP_WANTED-sockets"; sudo apt-get install -y "php$PHP_WANTED-common"; }
    rabbitmq_setup "$amqpHost" "$amqpPort" "$amqpVhost" "$amqpUser" "$amqpPassword"
  fi
}
# magento_services_args -> SVC_ARGS: options for bin/magento setup:install / setup:config:set
magento_services_args() {
  SVC_ARGS=()
  if [ "$cacheServer" != none ]; then
    SVC_ARGS+=(--cache-backend=redis --cache-backend-redis-server="$redisHost" --cache-backend-redis-port="$redisPort" --cache-backend-redis-db="$redisCacheDb"
      --page-cache=redis --page-cache-redis-server="$redisHost" --page-cache-redis-port="$redisPort" --page-cache-redis-db="$redisPageDb"
      --session-save=redis --session-save-redis-host="$redisSessionHost" --session-save-redis-port="$redisSessionPort" --session-save-redis-db="$redisSessionDb")
    if [ -n "$redisPassword" ]; then
      SVC_ARGS+=(--cache-backend-redis-password="$redisPassword" --page-cache-redis-password="$redisPassword" --session-save-redis-password="$redisPassword")
    fi
  fi
  if [ "$rabbitmq" = true ]; then
    SVC_ARGS+=(--amqp-host="$amqpHost" --amqp-port="$amqpPort" --amqp-user="$amqpUser" --amqp-password="$amqpPassword" --amqp-virtualhost="$amqpVhost")
  fi
}

# env_get WEBROOT PATH -> value at PATH (a/b/c) in app/etc/env.php, read as www-data; arrays as JSON. Exit 1 if missing.
env_get() {
  sudo -u www-data php -r '
    $e = @include $argv[1]; if (!is_array($e)) exit(1);
    foreach (explode("/", $argv[2]) as $k) { if (!is_array($e) || !array_key_exists($k, $e)) exit(1); $e = $e[$k]; }
    echo is_array($e) ? json_encode($e) : (is_bool($e) ? ($e ? "true" : "false") : $e);' -- "$1/app/etc/env.php" "$2" 2>/dev/null
}

# php_production_ini VERSION - Magento's recommended production PHP settings, for the web SAPIs and the CLI.
# Applies to EVERY site on this PHP version. opcache.validate_timestamps is left on (code changes still show up).
php_production_ini() {
  local v="$1" sapi dir
  for sapi in fpm apache2 cli; do
    dir="/etc/php/$v/$sapi/conf.d"; [ -d "$dir" ] || continue
    sudo tee "$dir/90-magentokit.ini" > /dev/null <<'INI'
; Written by magentokit (production install). Applies to every site on this PHP version.
memory_limit = 2G
realpath_cache_size = 10M
realpath_cache_ttl = 7200
display_errors = Off
expose_php = Off
opcache.enable = 1
opcache.memory_consumption = 512
opcache.interned_strings_buffer = 32
opcache.max_accelerated_files = 60000
opcache.save_comments = 1
opcache.consistency_checks = 0
INI
    echo "[OK] $dir/90-magentokit.ini"
  done
  if systemctl cat "php$v-fpm" >/dev/null 2>&1; then sudo systemctl restart "php$v-fpm"; fi
  if systemctl is-active --quiet apache2 2>/dev/null; then sudo systemctl reload apache2; fi
}

# write_run_sh WEBROOT production|developer "LANGS" - rebuild script in the project root
write_run_sh() {
  local root="$1" mode="$2" langs="${3:-en_US en_GB}"
  if [ "$mode" = production ]; then
    sudo tee "$root/run.sh" > /dev/null <<EOS
#!/bin/bash
# Production rebuild: the store is in maintenance mode while code is compiled.
# If a step fails the store STAYS in maintenance mode: fix it and run ./run.sh again
# (or bring it back as-is: sudo -u www-data php bin/magento maintenance:disable).
set -e
cd "\$(dirname "\$0")"
trap 'echo "[ERROR] Build failed - store left in maintenance mode"' ERR
sudo -u www-data php bin/magento maintenance:enable
sudo -u www-data php bin/magento setup:upgrade
sudo -u www-data php bin/magento setup:di:compile
sudo -u www-data php bin/magento setup:static-content:deploy -f $langs
sudo -u www-data php bin/magento cache:flush
for d in var pub generated; do if [ -d "\$d" ]; then sudo chmod -R g+w "\$d"; fi; done
sudo -u www-data php bin/magento maintenance:disable
EOS
  else
    sudo tee "$root/run.sh" > /dev/null <<EOS
#!/bin/bash
set -e
cd "\$(dirname "\$0")"
sudo -u www-data php bin/magento setup:upgrade
sudo -u www-data php bin/magento setup:di:compile
sudo -u www-data php bin/magento setup:static-content:deploy -f $langs
sudo -u www-data php bin/magento cache:clean
sudo -u www-data php bin/magento cache:flush
for d in var pub generated; do if [ -d "\$d" ]; then sudo chmod -R g+w "\$d"; fi; done
EOS
  fi
  sudo chmod +x "$root/run.sh"; sudo chown www-data:www-data "$root/run.sh"
}

# magento_go_production WEBROOT - production mode (compiles DI + deploys static content),
# indexers on schedule, Magento cron for www-data. Run after setup:install / setup:upgrade.
magento_go_production() {
  local root="$1"
  # env.php holds DB / RabbitMQ / Redis passwords: owner + group (www-data) only
  sudo chmod o-rwx "$root/app/etc/env.php" 2>/dev/null || true
  ( cd "$root"
    if ! command -v cron >/dev/null 2>&1 && [ ! -x /usr/sbin/cron ]; then echo "[INSTALL] cron"; sudo apt-get install -y cron; fi
    sudo systemctl enable cron; sudo systemctl start cron
    echo "[INFO] deploy:mode:set production (compiles code + deploys static content - this takes a while)"
    sudo -u www-data php bin/magento deploy:mode:set production
    sudo -u www-data php bin/magento indexer:set-mode schedule
    # --force replaces only THIS installation's block in www-data's crontab (other projects keep theirs)
    sudo -u www-data php bin/magento cron:install --force
    sudo -u www-data php bin/magento indexer:reindex || echo "[WARN] indexer:reindex reported errors - cron will retry"
    sudo -u www-data php bin/magento cache:flush
  )
  sudo crontab -u www-data -l 2>/dev/null | grep -qF "$root/bin/magento cron:run" && echo "[OK] Magento cron installed for www-data" || echo "[WARN] Magento cron not found in www-data's crontab - run: sudo -u www-data php $root/bin/magento cron:install"
}

# webserver_harden - hide server version/signature (production). Global for the web server, not per site.
webserver_harden() {
  if [ "$WEBSERVER" = nginx ]; then
    if sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*server_tokens[[:space:]]'; then
      sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*server_tokens[[:space:]]+off' && echo "[SKIP] nginx server_tokens already off" \
        || echo "[WARN] nginx sets server_tokens somewhere already - set it to off by hand (sudo nginx -T | grep server_tokens)"
    else
      echo "server_tokens off;   # magentokit: don't send the nginx version" | sudo tee /etc/nginx/conf.d/magentokit-hardening.conf > /dev/null
      if webserver_reload; then echo "[OK] nginx: server_tokens off"; else sudo rm -f /etc/nginx/conf.d/magentokit-hardening.conf; echo "[WARN] nginx rejected server_tokens - left as it was"; fi
    fi
  else
    # zz- so it loads after Debian's security.conf (ServerTokens OS), and the last setting wins
    sudo tee /etc/apache2/conf-available/zz-magentokit-hardening.conf > /dev/null <<'CONF'
# magentokit: don't send the Apache version / OS, no TRACE
ServerTokens Prod
ServerSignature Off
TraceEnable Off
CONF
    sudo a2enconf -q zz-magentokit-hardening
    if webserver_reload; then echo "[OK] Apache: ServerTokens Prod, ServerSignature Off, TraceEnable Off"; else sudo a2disconf -q zz-magentokit-hardening; echo "[WARN] Apache rejected the hardening config - left as it was"; fi
  fi
}
