#!/bin/bash
set -e
# =====================================================================
# OPENMAGE LTS - INTERACTIVE + NON-INTERACTIVE INSTALLER
# Usage:
#   ./install-openmage.sh                                    -> interactive
#   ./install-openmage.sh --defaults                         -> defaults, no prompts
#   ./install-openmage.sh --defaults --projectDir=openmage   -> defaults + override
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h) echo "Usage: ./install-openmage.sh [--defaults] [--projectDir=NAME] [--host=HOST] [--dbName=NAME] [--dbUser=USER] [--dbPassword=PASS] [--adminUser=USER] [--adminPassword=PASS] [--sampledata=true|false]"; exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    *) echo "Unknown arg: $arg"; exit 1 ;;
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
get_val "projectDir" "openmage" "Project directory name"
check_project_name "$projectDir"
if [ -n "${OVERRIDES[host]}" ]; then host="${OVERRIDES[host]}";
elif [ "$NON_INTERACTIVE" = true ]; then host="$projectDir.magento.com.local";
else read -p "Site host (blank = $projectDir.magento.com.local): " hostInput; if [ -z "$hostInput" ]; then host="$projectDir.magento.com.local"; else host="$hostInput"; fi; fi
check_host_name "$host"
baseUrl="http://$host/"
get_val "dbHost" "localhost" "DB Host"
if [ -n "${OVERRIDES[dbName]+x}" ]; then dbName="${OVERRIDES[dbName]}";
elif [ "$NON_INTERACTIVE" = true ]; then dbName="$projectDir";
else read -p "DB Name [$projectDir]: " inputDbName; if [ -z "$inputDbName" ]; then dbName="$projectDir"; else dbName="$inputDbName"; fi; fi
check_db_name "$dbName"
get_val "dbUser" "root" "DB User"
get_val "dbPassword" "Magento_2" "DB Password" "secret"
get_val "adminFirstname" "Admin" "Admin Firstname"
get_val "adminLastname" "User" "Admin Lastname"
get_val "adminEmail" "admin@your-domain.com" "Admin Email"
get_val "adminUser" "admin" "Admin Username"
get_val "adminPassword" "admin123" "Admin Password" "secret"
get_val "language" "en_US" "Language"
get_val "currency" "USD" "Currency"
get_val "timezone" "America/Chicago" "Timezone"
get_yn "sampledata" "y" "Install sample data?"
webRoot=/var/www/html/$projectDir
echo "=========================================="; echo "OpenMage Install: $baseUrl | DB: $dbName | Admin: $adminUser"; echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; fi
# --- Existing project folder: never delete silently (no backup would be made) ---
if [ -d "$webRoot" ]; then
  if [ "$NON_INTERACTIVE" = true ]; then
    echo "[ERROR] $webRoot already exists. Not deleting it without a backup."
    echo "        Use: ./install.sh --reinstall --platform=openmage --projectDir=$projectDir   (backs up first)"
    echo "        or:  ./uninstall.sh --projectDir=$projectDir   then run this again"
    exit 1
  fi
  read -p "WARNING: $webRoot already exists and will be DELETED WITHOUT BACKUP. Delete it? (y/n) [n]: " delConfirm; delConfirm=${delConfirm:-n}
  if [[ "$delConfirm" =~ ^[Yy]$ ]]; then DELETE_OLD_WEBROOT=true; else echo "Aborted. Tip: ./uninstall.sh --projectDir=$projectDir makes a backup first."; exit 1; fi
fi
command_exists() { command -v "$1" >/dev/null 2>&1; }
php_ext_loaded() { php -m | grep -qi "^$1$"; }
sudo apt-get update -y
# OpenMage LTS 20.x runs on PHP 8.1+; keep the PHP already installed (so a Magento 2 install on the
# same machine keeps its 8.2/8.3), and only install 8.3 when PHP is missing or older than 8.1
PHP_WANTED="8.3"
if command_exists php; then
  PHP_VER=$(php_version)
  if version_ge "$PHP_VER" "8.1"; then echo "[SKIP] php $PHP_VER found (OK for OpenMage)"; PHP_WANTED="$PHP_VER";
  else echo "[WARN] php is $PHP_VER, OpenMage needs 8.1+ - installing $PHP_WANTED"; php_install_and_switch "$PHP_WANTED"; fi
else
  echo "[INSTALL] php $PHP_WANTED"; php_install_and_switch "$PHP_WANTED"
fi
declare -A PHP_EXTS=(
  [bcmath]="php$PHP_WANTED-bcmath" [curl]="php$PHP_WANTED-curl" [gd]="php$PHP_WANTED-gd"
  [intl]="php$PHP_WANTED-intl" [mbstring]="php$PHP_WANTED-mbstring" [pdo_mysql]="php$PHP_WANTED-mysql"
  [soap]="php$PHP_WANTED-soap" [xsl]="php$PHP_WANTED-xsl" [zip]="php$PHP_WANTED-zip"
  [openssl]="php$PHP_WANTED-common" [hash]="php$PHP_WANTED-common" [dom]="php$PHP_WANTED-xml" [simplexml]="php$PHP_WANTED-xml"
)
for ext in "${!PHP_EXTS[@]}"; do
  pkg="${PHP_EXTS[$ext]}"
  if php_ext_loaded "$ext"; then echo "[SKIP] php-$ext already installed";
  else echo "[INSTALL] php-$ext missing - installing $pkg..."; sudo apt-get install -y "$pkg"; fi
done
if command_exists composer; then echo "[SKIP] composer: $(composer --version | head -1)";
else sudo apt-get install -y curl; php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"; php composer-setup.php --install-dir=/usr/local/bin --filename=composer; rm composer-setup.php; fi
if command_exists apache2; then echo "[SKIP] apache2"; else sudo apt-get install -y apache2; fi
sudo systemctl enable apache2; sudo systemctl start apache2 || true
if command_exists mysql; then echo "[SKIP] mysql"; else sudo apt-get install -y mysql-server; fi
sudo systemctl enable mysql; sudo systemctl start mysql || true
for tool in git unzip zip; do if command_exists $tool; then echo "[SKIP] $tool"; else sudo apt-get install -y $tool; fi; done
echo "[INFO] OpenMage does NOT need OpenSearch - skipping"
hosts_add "$host"
sudo tee "/etc/apache2/sites-available/$projectDir.conf" > /dev/null <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot $webRoot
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
sudo a2ensite "$projectDir.conf"; sudo a2enmod rewrite; sudo systemctl reload apache2
mysql_login "$dbUser" "$dbPassword" "$dbHost"
db_sql -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`"
if [ "${DELETE_OLD_WEBROOT:-false}" = true ]; then sudo rm -rf "$webRoot"; echo "[OK] Deleted old $webRoot"; fi
sudo -u www-data composer create-project --no-interaction openmage/magento-lts "$webRoot" --no-dev
cd "$webRoot"; sudo chown -R www-data:www-data .; sudo chmod -R g+w var/ media/ app/etc/ 2>/dev/null || true
sudo -u www-data php -f install.php -- --license_agreement_accepted "yes" --locale "$language" --timezone "$timezone" --default_currency "$currency" --db_host "$dbHost" --db_name "$dbName" --db_user "$dbUser" --db_pass "$dbPassword" --url "$baseUrl" --use_rewrites "yes" --use_secure "no" --secure_base_url "" --use_secure_admin "no" --admin_firstname "$adminFirstname" --admin_lastname "$adminLastname" --admin_email "$adminEmail" --admin_username "$adminUser" --admin_password "$adminPassword"
if [ "$sampledata" = true ]; then echo "[INFO] Installing OpenMage sample data..."; sudo -u www-data php -f shell/openmage-sample-data.php -- install 2>/dev/null || echo "[WARN] Sample data installer not found - install manually from Admin > System > Import"; fi
sudo chown -R www-data:www-data .; sudo chmod -R g+w var/ media/ app/etc/
echo ""; echo "=========================================="; echo "DONE - OPENMAGE!"; echo "Store: $baseUrl"; echo "Admin: ${baseUrl}admin - User: $adminUser (password as entered)"; echo "=========================================="