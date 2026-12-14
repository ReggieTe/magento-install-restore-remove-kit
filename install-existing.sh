#!/bin/bash
set -e
# =====================================================================
# EXISTING REPO INSTALL - Clone Git repo -> composer install -> setup:upgrade
# Usage:
#   ./install-existing.sh                                    -> interactive
#   ./install-existing.sh --defaults                         -> defaults, no prompts
#   ./install-existing.sh --defaults --projectDir=my-project --repoUrl=https://github.com/your-org/your-repo.git
# Git access (clone/fetch) runs as YOU, so your SSH keys / credential helper work for private
# repos; the checkout itself is owned by www-data.
# =====================================================================
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
NON_INTERACTIVE=false
declare -A OVERRIDES=()
for arg in "$@"; do
  case "$arg" in
    --defaults|--non-interactive|--yes|-y) NON_INTERACTIVE=true ;;
    --help|-h)
      echo "Usage: ./install-existing.sh [options]"
      echo "  --projectDir=NAME --repoUrl=URL --branch=BRANCH --envFile=PATH --dbName=NAME --dbUser=USER --dbPassword=PASS --skipComposer --skipDbCreate --skipVhost"
      exit 0 ;;
    --*=*) key="${arg%%=*}"; key="${key#--}"; val="${arg#*=}"; OVERRIDES["$key"]="$val" ;;
    --skipComposer|--skipDbCreate|--skipVhost) OVERRIDES["${arg#--}"]="true" ;;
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
echo "=========================================="; echo "  EXISTING REPO INSTALL"; echo "=========================================="
get_val "projectDir" "my-project" "Project directory name"
check_project_name "$projectDir"
get_val "repoUrl" "https://github.com/your-org/your-repo.git" "Git repo URL"
get_val "branch" "main" "Git branch (will fallback to master if main missing)"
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
get_val "envFile" "bk/env.php" "Path to env.php to copy (relative to script dir, blank to skip)"
get_yn "skipComposer" "n" "Skip composer install?"
get_yn "skipDbCreate" "n" "Skip DB create?"
get_yn "skipVhost" "n" "Skip vhost/hosts setup?"
webRoot=/var/www/html/$projectDir
echo ""; echo "=========================================="; echo "Project : $projectDir -> $webRoot"; echo "Repo    : $repoUrl (branch: $branch)"; echo "Host    : $host -> $baseUrl"; echo "DB      : $dbName @ $dbHost"; echo "EnvFile : $envFile"; echo "=========================================="
if [ "$NON_INTERACTIVE" = false ]; then read -p "Proceed? (y/n) [y]: " confirm; confirm=${confirm:-y}; [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }; fi
# --- Existing folder that is NOT a git checkout: never delete silently (no backup would be made) ---
if [ -d "$webRoot" ] && [ ! -d "$webRoot/.git" ] && [ "$NON_INTERACTIVE" = true ]; then
  echo "[ERROR] $webRoot exists but is not a git checkout. Not deleting it without a backup."
  echo "        Use: ./install.sh --reinstall --platform=existing --projectDir=$projectDir   (backs up first)"
  echo "        or:  ./uninstall.sh --projectDir=$projectDir   then run this again"
  exit 1
fi
echo "=== Checking system requirements ==="
command_exists() { command -v "$1" >/dev/null 2>&1; }
php_ext_loaded() { php -m | grep -qi "^$1$"; }
sudo apt-get update -y
PHP_WANTED="8.3"
# Keep the PHP already installed (the repo decides which version it needs); extension packages must match it
if command_exists php; then PHP_VER=$(php_version); echo "[SKIP] php found: $PHP_VER"; PHP_WANTED="$PHP_VER";
else echo "[INSTALL] php $PHP_WANTED"; php_install_and_switch "$PHP_WANTED"; fi
declare -A PHP_EXTS=(
  [bcmath]="php$PHP_WANTED-bcmath" [curl]="php$PHP_WANTED-curl" [gd]="php$PHP_WANTED-gd"
  [intl]="php$PHP_WANTED-intl" [mbstring]="php$PHP_WANTED-mbstring" [pdo_mysql]="php$PHP_WANTED-mysql"
  [soap]="php$PHP_WANTED-soap" [xsl]="php$PHP_WANTED-xsl" [zip]="php$PHP_WANTED-zip"
  [dom]="php$PHP_WANTED-xml" [simplexml]="php$PHP_WANTED-xml" [openssl]="php$PHP_WANTED-common"
)
for ext in "${!PHP_EXTS[@]}"; do pkg="${PHP_EXTS[$ext]}"; if php_ext_loaded "$ext"; then echo "[SKIP] php-$ext already installed"; else echo "[INSTALL] php-$ext missing - installing $pkg..."; sudo apt-get install -y "$pkg"; fi; done
if command_exists composer; then echo "[SKIP] composer: $(composer --version | head -1)";
else sudo apt-get install -y curl; php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"; php composer-setup.php --install-dir=/usr/local/bin --filename=composer; rm composer-setup.php; fi
if command_exists apache2; then echo "[SKIP] apache2"; else sudo apt-get install -y apache2; fi
sudo systemctl enable apache2; sudo systemctl start apache2 || true
if command_exists mysql; then echo "[SKIP] mysql"; else sudo apt-get install -y mysql-server; fi
sudo systemctl enable mysql; sudo systemctl start mysql || true
for tool in git unzip zip; do if command_exists $tool; then echo "[SKIP] $tool"; else sudo apt-get install -y $tool; fi; done
if [ "$skipVhost" = false ]; then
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
  sudo a2ensite "$projectDir.conf"; sudo a2enmod rewrite; sudo systemctl reload apache2; echo "[OK] Apache vhost: $host"
else echo "[SKIP] vhost/hosts setup"; fi
if [ "$skipDbCreate" = false ]; then mysql_login "$dbUser" "$dbPassword" "$dbHost"; db_sql -e "CREATE DATABASE IF NOT EXISTS \`$dbName\`"; echo "[OK] Database $dbName ready (NOT dropped - existing data kept)"; else echo "[SKIP] DB create"; fi
# --- Git: network access as the current user; checkout owned by www-data ---
if [ "$NON_INTERACTIVE" = true ]; then export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes"; fi
remote_has_branch() { git ls-remote --exit-code --heads "$repoUrl" "refs/heads/$1" >/dev/null 2>&1; }
www_git() { sudo -u www-data git -C "$webRoot" "$@"; }
if remote_has_branch "$branch"; then useBranch="$branch"
elif remote_has_branch master; then echo "[WARN] Branch '$branch' not found - using master"; useBranch=master
elif remote_has_branch main; then echo "[WARN] Branch '$branch' not found - using main"; useBranch=main
else
  echo "[ERROR] Cannot read branch '$branch' (or master/main) from $repoUrl"
  echo "        Check the URL and that 'git ls-remote $repoUrl' works for $(id -un) (SSH key / token)."
  exit 1
fi
GIT_TMP=$(mktemp -d)
if [ -d "$webRoot/.git" ]; then
  echo "[INFO] $webRoot already has .git - updating to origin/$useBranch"
  # Public repos: www-data can fetch directly. Private: fetch as you into a temp bare copy, then www-data fetches from it.
  if ! sudo -u www-data env GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" git -C "$webRoot" fetch origin "+refs/heads/$useBranch:refs/remotes/origin/$useBranch" 2>/dev/null; then
    echo "[INFO] www-data cannot fetch $repoUrl (private repo?) - fetching as $(id -un)"
    git clone --quiet --bare --single-branch --branch "$useBranch" "$repoUrl" "$GIT_TMP/src.git"
    sudo chown -R www-data:www-data "$GIT_TMP"
    www_git fetch "$GIT_TMP/src.git" "+refs/heads/$useBranch:refs/remotes/origin/$useBranch"
  fi
  www_git checkout "$useBranch" 2>/dev/null || www_git checkout -b "$useBranch" "origin/$useBranch"
  www_git merge --ff-only "origin/$useBranch" || { echo "[ERROR] Local branch has diverged from origin/$useBranch (local commits or changes) - resolve by hand in $webRoot"; sudo rm -rf "$GIT_TMP"; exit 1; }
else
  if [ -d "$webRoot" ]; then
    read -p "WARNING: $webRoot exists but no .git. DELETE WITHOUT BACKUP? (y/n) [n]: " delConfirm; delConfirm=${delConfirm:-n}; [[ "$delConfirm" =~ ^[Yy]$ ]] && sudo rm -rf "$webRoot" || { echo "Aborted. Tip: ./uninstall.sh --projectDir=$projectDir makes a backup first."; exit 1; }
  fi
  echo "[CLONE] $repoUrl -> $webRoot (branch: $useBranch, as $(id -un))"
  git clone --branch "$useBranch" "$repoUrl" "$GIT_TMP/repo"
  sudo mv "$GIT_TMP/repo" "$webRoot"
  sudo chown -R www-data:www-data "$webRoot"
fi
sudo rm -rf "$GIT_TMP"
cd "$webRoot"
sudo -u www-data git config core.fileMode false
if [ -f "$SCRIPT_DIR/run.sh" ]; then sudo cp "$SCRIPT_DIR/run.sh" "$webRoot/run.sh"; echo "[OK] Copied run.sh from $SCRIPT_DIR";
elif [ -f ./run.sh ]; then echo "[SKIP] run.sh already in project";
else
  echo "[CREATE] run.sh not found - creating default"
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
fi
sudo chmod +x run.sh; sudo chown www-data:www-data run.sh
if [ -n "$envFile" ] && [ "$envFile" != "skip" ] && [ "$envFile" != "none" ]; then
  if [ -f "$SCRIPT_DIR/$envFile" ]; then sudo mkdir -p app/etc; sudo cp "$SCRIPT_DIR/$envFile" app/etc/env.php; echo "[OK] Copied env.php from $SCRIPT_DIR/$envFile";
  elif [ -f "$envFile" ]; then sudo cp "$envFile" app/etc/env.php; echo "[OK] Copied env.php from $envFile";
  elif [ -f app/etc/env.php ]; then echo "[SKIP] app/etc/env.php already exists in repo - keeping it";
  else echo "[WARN] env.php not found at $SCRIPT_DIR/$envFile and not in repo"; echo "       Project will need manual env.php or setup:install"; fi
else echo "[SKIP] env.php copy skipped"; fi
# Composer runs as www-data: give it its own COMPOSER_HOME holding the repo.magento.com keys
# (kept out of the git checkout so auth.json can't be committed by accident)
COMPOSER_HOME_DIR=/var/www/.config/composer
sudo install -d -o www-data -g www-data -m 700 "$COMPOSER_HOME_DIR" "$COMPOSER_HOME_DIR/cache"
if [ -f "$SCRIPT_DIR/auth.json" ]; then sudo install -o www-data -g www-data -m 600 "$SCRIPT_DIR/auth.json" "$COMPOSER_HOME_DIR/auth.json"; echo "[OK] auth.json installed for www-data composer";
elif ! sudo test -f "$COMPOSER_HOME_DIR/auth.json" && [ ! -f auth.json ]; then echo "[WARN] No auth.json in $SCRIPT_DIR - composer install fails if the repo needs repo.magento.com packages"; fi
sudo chown -R www-data:www-data .
sudo find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w {} + 2>/dev/null || true
sudo find var generated vendor pub/static pub/media app/etc -type d -exec chmod g+ws {} + 2>/dev/null || true
sudo chmod u+x bin/magento 2>/dev/null || true
if [ "$skipComposer" = false ]; then echo "[INFO] Running composer install (this takes a while)..."; COMPOSER_BIN="$(command -v composer)"; sudo -u www-data env COMPOSER_HOME="$COMPOSER_HOME_DIR" COMPOSER_CACHE_DIR="$COMPOSER_HOME_DIR/cache" php -d xdebug.mode=off "$COMPOSER_BIN" install --no-interaction --optimize-autoloader; else echo "[SKIP] composer install"; fi
echo "[INFO] Running ./run.sh (setup:upgrade + di:compile + static deploy)..."; bash ./run.sh   # run.sh calls "sudo -u www-data" itself - running it AS www-data fails (www-data has no sudo)
sudo -u www-data php bin/magento deploy:mode:set developer 2>/dev/null || true
sudo -u www-data php bin/magento cache:clean; sudo -u www-data php bin/magento cache:flush
echo ""; echo "=========================================="; echo "DONE - EXISTING REPO!"; echo "Store: $baseUrl"; echo "Admin: ${baseUrl}admin"; echo "Rebuild: cd $webRoot && ./run.sh"; echo "Update:  cd $webRoot && git pull && composer install && ./run.sh"; echo "=========================================="