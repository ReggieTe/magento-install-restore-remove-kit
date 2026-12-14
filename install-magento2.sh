#!/bin/bash
set -e
# =====================================================================
# MAGENTO 2.4.7-p3 - INTERACTIVE + NON-INTERACTIVE INSTALLER
# Usage:
#   ./install-magento2.sh                                    -> interactive
#   ./install-magento2.sh --defaults                         -> defaults, no prompts
#   ./install-magento2.sh --defaults --projectDir=myshop     -> defaults + override
#   ./install-magento2.sh --help
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      echo "Usage: ./install-magento2.sh [options]"
      echo "  --projectDir=NAME --host=HOST --dbHost=HOST --dbName=NAME --dbUser=USER --dbPassword=PASS"
      echo "  --adminFirstname=NAME --adminLastname=NAME --adminEmail=EMAIL --adminUser=USER --adminPassword=PASS"
      echo "  --language=CODE --currency=CODE --timezone=TZ --useRewrites=1|0 --local=true|false --sampledata=true|false --startOpenSearch=true|false"
      echo "  --searchHost=HOST --searchPort=PORT   (OpenSearch, default localhost:9200)"
      exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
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
if [ "$NON_INTERACTIVE" = true ]; then echo "=========================================="; echo "  NON-INTERACTIVE MODE - USING DEFAULTS"; echo "==========================================";
else echo "=========================================="; echo "  MAGENTO 2.4.7-p3 INTERACTIVE INSTALLER"; echo "  Press ENTER to accept [default] value"; echo "=========================================="; echo ""; fi
get_val "projectDir" "test" "Project directory name (also DB name)"
check_project_name "$projectDir"
if [ -n "${OVERRIDES[host]}" ]; then host="${OVERRIDES[host]}"; echo "[ARG] host = $host";
elif [ "$NON_INTERACTIVE" = true ]; then host="$projectDir.magento.com.local"; echo "[DEFAULT] host = $host";
else read -p "Site host (leave blank to auto = $projectDir.magento.com.local): " hostInput; if [ -z "$hostInput" ]; then host="$projectDir.magento.com.local"; else host="$hostInput"; fi; fi
check_host_name "$host"
baseUrl="http://$host/"
if [ "$NON_INTERACTIVE" = false ]; then echo ""; echo "--- Database ---"; fi
get_val "dbHost" "localhost" "DB Host"
if [ -n "${OVERRIDES[dbName]+x}" ]; then dbName="${OVERRIDES[dbName]}"; echo "[ARG] dbName = $dbName";
elif [ "$NON_INTERACTIVE" = true ]; then dbName="$projectDir"; echo "[DEFAULT] dbName = $dbName";
else read -p "DB Name [$projectDir]: " inputDbName; if [ -z "$inputDbName" ]; then dbName="$projectDir"; else dbName="$inputDbName"; fi; fi
check_db_name "$dbName"
get_val "dbUser" "root" "DB User"
get_val "dbPassword" "Magento_2" "DB Password" "secret"
if [ "$NON_INTERACTIVE" = false ]; then echo ""; echo "--- Admin User ---"; fi
get_val "adminFirstname" "Admin" "Admin Firstname"
get_val "adminLastname" "User" "Admin Lastname"
get_val "adminEmail" "admin@your-domain.com" "Admin Email"
get_val "adminUser" "admin" "Admin Username"
get_val "adminPassword" "admin123" "Admin Password" "secret"
if [ "$NON_INTERACTIVE" = false ]; then echo ""; echo "--- Store Settings ---"; fi
get_val "language" "en_US" "Language"
get_val "currency" "USD" "Currency"
get_val "timezone" "America/Chicago" "Timezone"
get_val "useRewrites" "1" "Use Rewrites (1=yes, 0=no)"
if [ "$NON_INTERACTIVE" = false ]; then echo ""; echo "--- Options ---"; fi
get_yn "local" "y" "Local dev mode? (disables 2FA)"
get_yn "sampledata" "y" "Install sample data?"
get_yn "startOpenSearch" "y" "Start OpenSearch automatically?"
searchHost="${OVERRIDES[searchHost]:-localhost}"; searchPort="${OVERRIDES[searchPort]:-9200}"
echo ""; echo "=========================================="; echo "  CONFIRM INSTALL"; echo "=========================================="
echo "Project Dir : $projectDir"; echo "Host        : $host"; echo "URL         : $baseUrl"
echo "DB          : $dbName @ $dbHost (user: $dbUser)"; echo "Admin       : $adminUser / $adminEmail"
echo "Language    : $language | Currency: $currency | Timezone: $timezone"; echo "Local       : $local | Sample Data: $sampledata"
echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; if [[ ! "$confirm" =~ ^[Yy]$ ]]; then echo "Aborted."; exit 0; fi; else echo "[AUTO] Proceeding without confirmation (--defaults)"; fi
echo ""
webRoot=/var/www/html/$projectDir
# --- Existing project folder: never delete silently (no backup would be made) ---
if [ -d "$webRoot" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then
    echo "[ERROR] $webRoot already exists. Not deleting it without a backup."
    echo "        Use: ./install.sh --reinstall --platform=magento2 --projectDir=$projectDir   (backs up first)"
    echo "        or:  ./uninstall.sh --projectDir=$projectDir   then run this again"
    exit 1
  fi
  read -p "WARNING: $webRoot already exists and will be DELETED WITHOUT BACKUP. Delete it? (y/n) [n]: " delConfirm; delConfirm=${delConfirm:-n}
  if [[ "$delConfirm" =~ ^[Yy]$ ]]; then DELETE_OLD_WEBROOT=true; else echo "Aborted. Tip: ./uninstall.sh --projectDir=$projectDir makes a backup first."; exit 1; fi
fi
# --- repo.magento.com credentials: needed BEFORE composer create-project ---
COMPOSER_HOME_DIR=/var/www/.config/composer
if [ -f "$SCRIPT_DIR/auth.json" ]; then echo "[OK] auth.json found: $SCRIPT_DIR/auth.json";
elif sudo test -f "$COMPOSER_HOME_DIR/auth.json"; then echo "[OK] auth.json already in $COMPOSER_HOME_DIR";
else echo "[ERROR] No repo.magento.com keys. Put auth.json in $SCRIPT_DIR (see README) and run again."; exit 1; fi
# --- OpenSearch: setup:install cannot work without it, so check now, not after a 10-minute composer run ---
search_up() { timeout 2 bash -c "</dev/tcp/$searchHost/$searchPort" 2>/dev/null; }
if search_up; then echo "[OK] OpenSearch reachable at $searchHost:$searchPort";
elif [ "$searchHost" = localhost ] && [ "$startOpenSearch" = true ] && systemctl cat opensearch >/dev/null 2>&1; then echo "[INFO] OpenSearch installed but not running - will start it";
else
  echo "[ERROR] OpenSearch is not reachable at $searchHost:$searchPort (Magento 2.4.7 requires it)."
  echo "        Install/start OpenSearch 2.x first, or point to one with --searchHost=HOST --searchPort=PORT"
  exit 1
fi
echo "=== Checking system requirements ==="
command_exists() { command -v "$1" >/dev/null 2>&1; }
php_ext_loaded() { php -m | grep -qi "^$1$"; }
if ! command_exists sudo; then echo "ERROR: sudo not found"; exit 1; fi
sudo apt-get update -y
# Magento 2.4.7 supports PHP 8.2 and 8.3; keep a supported one, otherwise install 8.3
PHP_WANTED="8.3"
if command_exists php; then
  PHP_VER=$(php_version)
  case "$PHP_VER" in
    8.2|8.3) echo "[SKIP] php $PHP_VER found (supported by Magento 2.4.7)"; PHP_WANTED="$PHP_VER" ;;
    *) echo "[WARN] php is $PHP_VER, Magento 2.4.7-p3 needs 8.2 or 8.3 - installing $PHP_WANTED"; php_install_and_switch "$PHP_WANTED" ;;
  esac
else
  echo "[INSTALL] php $PHP_WANTED not found - installing..."; php_install_and_switch "$PHP_WANTED"
fi
declare -A PHP_EXTS=(
  [bcmath]="php$PHP_WANTED-bcmath" [ctype]="php$PHP_WANTED-common" [curl]="php$PHP_WANTED-curl"
  [dom]="php$PHP_WANTED-xml" [gd]="php$PHP_WANTED-gd" [hash]="php$PHP_WANTED-common"
  [iconv]="php$PHP_WANTED-common" [intl]="php$PHP_WANTED-intl" [mbstring]="php$PHP_WANTED-mbstring"
  [openssl]="php$PHP_WANTED-common" [pdo_mysql]="php$PHP_WANTED-mysql" [simplexml]="php$PHP_WANTED-xml"
  [soap]="php$PHP_WANTED-soap" [sodium]="php$PHP_WANTED-common" [xsl]="php$PHP_WANTED-xsl" [zip]="php$PHP_WANTED-zip"
)
for ext in "${!PHP_EXTS[@]}"; do
  pkg="${PHP_EXTS[$ext]}"
  if php_ext_loaded "$ext"; then echo "[SKIP] php-$ext already installed";
  else echo "[INSTALL] php-$ext missing - installing $pkg..."; sudo apt-get install -y "$pkg"; fi
done
if command_exists composer; then echo "[SKIP] composer already installed: $(composer --version | head -1)";
else echo "[INSTALL] composer missing - installing..."; sudo apt-get install -y curl; php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"; php composer-setup.php --install-dir=/usr/local/bin --filename=composer; rm composer-setup.php; echo "[OK] composer installed"; fi
if command_exists apache2; then echo "[SKIP] apache2 already installed"; else echo "[INSTALL] apache2 missing - installing..."; sudo apt-get install -y apache2; fi
sudo systemctl enable apache2; sudo systemctl start apache2 || true
if command_exists mysql; then echo "[SKIP] mysql already installed"; else echo "[INSTALL] mysql missing - installing mysql-server..."; sudo apt-get install -y mysql-server; fi
sudo systemctl enable mysql; sudo systemctl start mysql || true
for tool in git unzip zip; do
  if command_exists $tool; then echo "[SKIP] $tool already installed"; else echo "[INSTALL] $tool missing - installing..."; sudo apt-get install -y $tool; fi
done
echo "=== All checks done, continuing to Magento install ==="; echo ""
hosts_add "$host"
sudo tee "/etc/apache2/sites-available/$projectDir.conf" > /dev/null <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot $webRoot/pub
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
sudo a2ensite "$projectDir.conf"; sudo a2enmod rewrite; sudo systemctl reload apache2; echo "[OK] Apache vhost created: $host"
mysql_login "$dbUser" "$dbPassword" "$dbHost"
db_sql -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`"; echo "[OK] Database $dbName ready"
if [ "${DELETE_OLD_WEBROOT:-false}" = true ]; then sudo rm -rf "$webRoot"; echo "[OK] Deleted old $webRoot"; fi
# Composer runs as www-data: give it its own COMPOSER_HOME holding the repo.magento.com keys
sudo install -d -o www-data -g www-data -m 700 "$COMPOSER_HOME_DIR" "$COMPOSER_HOME_DIR/cache"
if [ -f "$SCRIPT_DIR/auth.json" ]; then sudo install -o www-data -g www-data -m 600 "$SCRIPT_DIR/auth.json" "$COMPOSER_HOME_DIR/auth.json"; echo "[OK] auth.json installed for www-data composer"; fi
COMPOSER_BIN="$(command -v composer)"
sudo -u www-data env COMPOSER_HOME="$COMPOSER_HOME_DIR" COMPOSER_CACHE_DIR="$COMPOSER_HOME_DIR/cache" php -d xdebug.mode=off "$COMPOSER_BIN" create-project --no-interaction --repository-url=https://repo.magento.com/ magento/project-community-edition=2.4.7-p3 "$webRoot"
cd "$webRoot"
# bin/magento sampledata:deploy runs its own composer and reads ./auth.json from the project root
if [ -f "$SCRIPT_DIR/auth.json" ]; then sudo install -o www-data -g www-data -m 600 "$SCRIPT_DIR/auth.json" ./auth.json; echo "[OK] Copied auth.json into project";
else sudo cp "$COMPOSER_HOME_DIR/auth.json" ./auth.json && sudo chown www-data:www-data ./auth.json && sudo chmod 600 ./auth.json; fi
sudo find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w {} + 2>/dev/null || true
sudo find var generated vendor pub/static pub/media app/etc -type d -exec chmod g+ws {} + 2>/dev/null || true
sudo chown -R www-data:www-data .; sudo chmod u+x bin/magento
if ! search_up; then
  if [ "$startOpenSearch" = true ]; then echo "[START] Starting opensearch..."; sudo systemctl enable opensearch; sudo systemctl start opensearch; fi
  for i in $(seq 1 30); do search_up && break; sleep 2; done
  search_up || { echo "[ERROR] OpenSearch did not come up on $searchHost:$searchPort - check: sudo systemctl status opensearch"; exit 1; }
fi
echo "[OK] OpenSearch up on $searchHost:$searchPort"
sudo -u www-data php bin/magento setup:install \
  --base-url="$baseUrl" --db-host="$dbHost" --db-name="$dbName" --db-user="$dbUser" --db-password="$dbPassword" \
  --admin-firstname="$adminFirstname" --admin-lastname="$adminLastname" --admin-email="$adminEmail" \
  --admin-user="$adminUser" --admin-password="$adminPassword" \
  --language="$language" --currency="$currency" --timezone="$timezone" --use-rewrites="$useRewrites" \
  --search-engine=opensearch --opensearch-host="$searchHost" --opensearch-port="$searchPort"
if [ "$local" = true ]; then echo "[INFO] Local mode - disabling 2FA"; sudo -u www-data php bin/magento module:disable Magento_AdminAdobeImsTwoFactorAuth Magento_TwoFactorAuth; fi
if [ "$sampledata" = true ]; then echo "[INFO] Deploying sample data..."; sudo -u www-data php bin/magento sampledata:deploy; sudo -u www-data php bin/magento setup:upgrade; fi
sudo tee run.sh > /dev/null <<'EOS'
#!/bin/bash
set -e
cd "$(dirname "$0")"
sudo -u www-data php bin/magento setup:upgrade
sudo -u www-data php bin/magento setup:di:compile
sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB
sudo -u www-data php bin/magento cache:clean
sudo -u www-data php bin/magento cache:flush
for d in var pub generated; do if [ -d "$d" ]; then sudo chmod -R g+w "$d"; fi; done
EOS
sudo chmod +x run.sh; sudo chown www-data:www-data run.sh
sudo -u www-data php bin/magento deploy:mode:set developer
sudo -u www-data php bin/magento setup:upgrade
sudo -u www-data php bin/magento setup:di:compile
sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB
sudo -u www-data php bin/magento cache:clean
sudo -u www-data php bin/magento cache:flush
sudo find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w {} + 2>/dev/null || true
sudo find var generated vendor pub/static pub/media app/etc -type d -exec chmod g+ws {} + 2>/dev/null || true
echo ""; echo "=========================================="; echo "DONE!"; echo "Store: $baseUrl"; echo "Admin: ${baseUrl}admin - User: $adminUser (password as entered)"; echo "To rebuild later: cd $webRoot && ./run.sh"; echo "=========================================="