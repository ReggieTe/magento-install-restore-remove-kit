#!/bin/bash
# =====================================================================
# PRE-PRODUCTION CHECK - read-only go-live checklist for one Magento 2 project
# Usage:
#   ./preprod-check.sh --projectDir=shop            -> PASS / WARN / FAIL per check
#   ./preprod-check.sh --projectDir=shop --strict   -> WARN counts as failure too (for CI / deploy gates)
#   ./preprod-check.sh --help
# Changes nothing. Exit code: 0 = no FAIL (and no WARN with --strict), 1 = something to fix, 2 = can't check.
# =====================================================================
set -o pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/common.sh"
projectDir=""; STRICT=false
for arg in "$@"; do
  case "$arg" in
    --projectDir=*) projectDir="${arg#*=}" ;;
    --strict) STRICT=true ;;
    --defaults|--non-interactive|--yes|-y) ;;   # nothing to ask anyway
    --help|-h) sed -n '4,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown arg: $arg (use --help)"; exit 2 ;;
  esac
done
[ -n "$projectDir" ] || { echo "[ERROR] --projectDir=NAME is required"; exit 2; }
check_project_name "$projectDir"
webRoot=/var/www/html/$projectDir
if [ ! -f "$webRoot/bin/magento" ]; then
  if [ -f "$webRoot/app/Mage.php" ]; then echo "[ERROR] $webRoot is OpenMage - this check covers Magento 2 only"; else echo "[ERROR] $webRoot is not a Magento 2 project"; fi
  exit 2
fi
cd "$webRoot" || exit 2

NPASS=0; NWARN=0; NFAIL=0
pass() { echo "  [PASS] $1"; NPASS=$((NPASS+1)); }
warn() { echo "  [WARN] $1"; NWARN=$((NWARN+1)); }
fail() { echo "  [FAIL] $1"; NFAIL=$((NFAIL+1)); }
info() { echo "  [INFO] $1"; }
section() { echo ""; echo "== $1 =="; }
M() { sudo -u www-data php -d memory_limit=-1 bin/magento --no-ansi "$@" 2>&1; }
# to_mb 2G|512M|-1 -> megabytes (-1 = unlimited -> big number)
to_mb() { local v="${1^^}"; case "$v" in -1) echo 999999 ;; *G) echo $(( ${v%G} * 1024 )) ;; *M) echo "${v%M}" ;; *K) echo $(( ${v%K} / 1024 )) ;; *) echo $(( ${v:-0} / 1048576 )) ;; esac; }
svc_check() {   # svc_check UNIT LABEL - must be running and enabled at boot
  if ! systemctl cat "$1" >/dev/null 2>&1; then fail "$2: service $1 not installed"; return; fi
  if systemctl is-active --quiet "$1"; then
    if systemctl is-enabled --quiet "$1" 2>/dev/null; then pass "$2 running + enabled at boot"; else warn "$2 running but not enabled at boot: sudo systemctl enable $1"; fi
  else fail "$2 not running: sudo systemctl start $1"; fi
}

echo "=========================================="; echo "  PRE-PRODUCTION CHECK: $projectDir"; echo "=========================================="

# ---------------------------------------------------------------- Magento
section "Magento"
mode=$(M deploy:mode:show)
case "$mode" in *production*) pass "Deploy mode: production" ;; *) fail "Deploy mode is not production ($(echo "$mode" | tail -1)): sudo -u www-data php bin/magento deploy:mode:set production" ;; esac
if out=$(M setup:db:status); then pass "DB schema and data up to date"; else fail "DB not up to date - run setup:upgrade: $(echo "$out" | head -1)"; fi
case "$(M maintenance:status)" in *"is active"*) warn "Maintenance mode is ON" ;; *) pass "Maintenance mode off" ;; esac
off=$(M cache:status | grep -E ':[[:space:]]*0[[:space:]]*$' | cut -d: -f1 | xargs)
if [ -z "$off" ]; then pass "All cache types enabled"; else warn "Cache types disabled: $off (bin/magento cache:enable)"; fi
onsave=$(M indexer:show-mode | grep -i "Update on Save" | grep -vi "Customer Grid" | cut -d: -f1 | xargs)   # Customer Grid only supports "on save"
if [ -z "$onsave" ]; then pass "Indexers: Update by Schedule"; else warn "Indexers on 'Update on Save': $onsave (bin/magento indexer:set-mode schedule)"; fi
if M indexer:status | grep -qi "reindex required"; then warn "Some indexers need a reindex (cron does it if it runs; or bin/magento indexer:reindex)"; else pass "No indexer needs a reindex"; fi
modules=$(M module:status)
enabled=$(echo "$modules" | sed -n '/List of enabled modules/,/List of disabled modules/p')
if echo "$enabled" | grep -qx "Magento_TwoFactorAuth"; then pass "Admin 2FA (Magento_TwoFactorAuth) enabled"; else fail "Admin 2FA is disabled: bin/magento module:enable Magento_TwoFactorAuth Magento_AdminAdobeImsTwoFactorAuth"; fi
sample=$(echo "$enabled" | grep -i "SampleData" | xargs)
if [ -z "$sample" ]; then pass "No sample data modules"; else warn "Sample data modules enabled: $sample"; fi
adminUri=$(M info:adminuri | grep -i "Admin URI" | awk '{print $NF}')
case "$adminUri" in /admin|/admin/|"") warn "Admin URL is the guessable '/admin': bin/magento setup:config:set --backend-frontname=admin_<something>" ;; *) pass "Admin URL is not /admin ($adminUri)" ;; esac
config=$(M config:show)
cfg() { echo "$config" | awk -v k="$1" -F ' - ' '$1==k {print $2; exit}'; }
secureUrl=$(cfg web/secure/base_url); unsecureUrl=$(cfg web/unsecure/base_url)
case "$secureUrl" in https://*) pass "Secure base URL is HTTPS ($secureUrl)" ;; *) warn "Secure base URL is not HTTPS (${secureUrl:-unset}) - set up TLS, then web/secure/base_url" ;; esac
[ "$(cfg web/secure/use_in_frontend)" = 1 ] && pass "HTTPS used on the storefront" || warn "web/secure/use_in_frontend is not 1 (storefront not on HTTPS)"
[ "$(cfg web/secure/use_in_adminhtml)" = 1 ] && pass "HTTPS used in the admin" || warn "web/secure/use_in_adminhtml is not 1 (admin login not on HTTPS)"
case "$unsecureUrl" in https://*) ;; *) [ "$(cfg web/secure/use_in_frontend)" = 1 ] && warn "Unsecure base URL is still http:// ($unsecureUrl) - set it to https:// too" ;; esac
engine=$(cfg catalog/search/engine)
sHost=$(cfg catalog/search/opensearch_server_hostname); sPort=$(cfg catalog/search/opensearch_server_port)
[ -n "$engine" ] || engine=$(env_get "$webRoot" system/default/catalog/search/engine || true)
[ -n "$sHost" ] || sHost=$(env_get "$webRoot" system/default/catalog/search/opensearch_server_hostname || echo localhost)
[ -n "$sPort" ] || sPort=$(env_get "$webRoot" system/default/catalog/search/opensearch_server_port || echo 9200)
sHost="${sHost#http://}"; sHost="${sHost#https://}"
if tcp_open "$sHost" "$sPort"; then pass "Search (${engine:-opensearch}) reachable on $sHost:$sPort"; else fail "Search (${engine:-opensearch}) NOT reachable on $sHost:$sPort"; fi

# ---------------------------------------------------------------- env.php: Redis / Valkey / RabbitMQ
section "Cache, sessions and queues (app/etc/env.php)"
mageMode=$(env_get "$webRoot" MAGE_MODE || true)
[ "$mageMode" = production ] && pass "env.php MAGE_MODE = production" || warn "env.php MAGE_MODE = ${mageMode:-unset}"
redis_check() {   # redis_check LABEL ENVPATH(backend) HOSTKEY PORTKEY DBKEY PASSKEY
  local label="$1" be h p db pw
  be=$(env_get "$webRoot" "$2" || true)
  case "$be" in
    *[Rr]edis*|*Cm_Cache_Backend_Redis*)
      h=$(env_get "$webRoot" "$3" || echo 127.0.0.1); p=$(env_get "$webRoot" "$4" || echo 6379)
      db=$(env_get "$webRoot" "$5" || echo 0); pw=$(env_get "$webRoot" "$6" || true)
      if kv_ping "$h" "$p" "$pw"; then pass "$label on Redis/Valkey $h:$p db $db (answers PING)"; else fail "$label configured for Redis/Valkey $h:$p but it does not answer"; fi
      REDIS_DBS+=("$h:$p:$db")
      REDIS_SERVERS+=("$h:$p:$pw") ;;
    *) warn "$label not on Redis/Valkey (${be:-default file backend}): ./services.sh --projectDir=$projectDir" ;;
  esac
}
REDIS_DBS=(); REDIS_SERVERS=()
redis_check "Cache" cache/frontend/default/backend cache/frontend/default/backend_options/server cache/frontend/default/backend_options/port cache/frontend/default/backend_options/database cache/frontend/default/backend_options/password
redis_check "Full-page cache" cache/frontend/page_cache/backend cache/frontend/page_cache/backend_options/server cache/frontend/page_cache/backend_options/port cache/frontend/page_cache/backend_options/database cache/frontend/page_cache/backend_options/password
sessSave=$(env_get "$webRoot" session/save || true)
if [ "$sessSave" = redis ]; then
  h=$(env_get "$webRoot" session/redis/host || echo 127.0.0.1); p=$(env_get "$webRoot" session/redis/port || echo 6379)
  db=$(env_get "$webRoot" session/redis/database || echo 2); pw=$(env_get "$webRoot" session/redis/password || true)
  if kv_ping "$h" "$p" "$pw"; then pass "Sessions on Redis/Valkey $h:$p db $db"; else fail "Sessions configured for Redis/Valkey $h:$p but it does not answer"; fi
  REDIS_DBS+=("$h:$p:$db"); REDIS_SERVERS+=("$h:$p:$pw")
else warn "Sessions stored in '${sessSave:-files}', not Redis/Valkey: ./services.sh --projectDir=$projectDir"; fi
# Two projects on the same Redis DB flush each other's cache (cache:flush empties the whole DB)
if [ ${#REDIS_DBS[@]} -gt 0 ]; then
  clash=""
  for other in /var/www/html/*/app/etc/env.php; do
    oroot="${other%/app/etc/env.php}"; [ "$oroot" = "$webRoot" ] && continue
    for k in cache/frontend/default/backend_options cache/frontend/page_cache/backend_options session/redis; do
      od=$(sudo -u www-data php -r '$e=@include $argv[1]; foreach(explode("/",$argv[2]) as $x){ if(!is_array($e)||!isset($e[$x])) exit(1); $e=$e[$x]; }
        $h=$e["server"]??$e["host"]??null; if($h===null) exit(1); echo $h.":".($e["port"]??6379).":".($e["database"]??0);' -- "$other" "$k" 2>/dev/null) || continue
      for mine in "${REDIS_DBS[@]}"; do [ "$mine" = "$od" ] && clash="$clash $(basename "$oroot")($od)"; done
    done
  done
  if [ -z "$clash" ]; then pass "Redis DBs not shared with other projects in /var/www/html"; else warn "Redis DBs shared with:$clash - give each project its own --redisCacheDb/--redisPageDb/--redisSessionDb"; fi
  # Cache and sessions want opposite eviction rules, so they belong on separate instances
  cacheSrv=$(env_get "$webRoot" cache/frontend/default/backend_options/server || true):$(env_get "$webRoot" cache/frontend/default/backend_options/port || echo 6379)
  sessSrv=""; [ "$sessSave" = redis ] && sessSrv=$(env_get "$webRoot" session/redis/host || echo 127.0.0.1):$(env_get "$webRoot" session/redis/port || echo 6379)
  if [ -n "$sessSrv" ] && [ "$sessSrv" = "$cacheSrv" ]; then
    warn "Sessions share the cache's Redis/Valkey ($cacheSrv): when memory fills, either cache writes fail or sessions (logins, carts) get evicted. Separate instance: ./services.sh --projectDir=$projectDir --redisSessionPort=6380"
  elif [ -n "$sessSrv" ]; then pass "Sessions on their own Redis/Valkey instance ($sessSrv)"; fi
  # Server-side settings (needs redis-cli / valkey-cli)
  if [ -n "$(kv_cli)" ]; then
    kv_server_check() {   # kv_server_check ROLE HOST:PORT PASSWORD
      local role="$1" h="${2%%:*}" p="${2##*:}" pw="$3" mm pol ver
      mm=$(kv_cmd "$h" "$p" "$pw" config get maxmemory | sed -n 2p)
      pol=$(kv_cmd "$h" "$p" "$pw" config get maxmemory-policy | sed -n 2p)
      if [ -z "$mm" ]; then info "$role server $2: could not read its config (CONFIG disabled?)"; return; fi
      if [ "$role" = Cache ]; then
        if [ "$mm" = 0 ]; then warn "Cache server $2: maxmemory unlimited - cache can take all RAM (set maxmemory + maxmemory-policy allkeys-lru)"
        elif [[ "$pol" != allkeys-* ]]; then warn "Cache server $2: maxmemory-policy $pol - when full, cache writes fail; use allkeys-lru"
        else pass "Cache server $2: maxmemory $((mm/1048576)) MB, $pol"; fi
      else
        if [ "$pol" != noeviction ]; then warn "Session server $2: maxmemory-policy $pol - sessions (logins, carts) can be evicted; use noeviction"
        else pass "Session server $2: noeviction$([ "$mm" != 0 ] && echo ", maxmemory $((mm/1048576)) MB")"; fi
      fi
      ver=$(kv_cmd "$h" "$p" "$pw" info server | tr -d '\r' | grep -E '^(valkey_version|redis_version):' | head -1)
      case "${ver#*:}" in [0-6].*) warn "$role server $2 is ${ver/:/ } - Magento 2.4.7 is supported on Redis 7.2 / Valkey 8" ;; *) ;; esac
    }
    kv_server_check Cache "$cacheSrv" "$(env_get "$webRoot" cache/frontend/default/backend_options/password || true)"
    if [ -n "$sessSrv" ] && [ "$sessSrv" != "$cacheSrv" ]; then kv_server_check Session "$sessSrv" "$(env_get "$webRoot" session/redis/password || true)"; fi
  else info "redis-cli / valkey-cli not installed - skipped maxmemory / eviction / version checks"; fi
fi
amqpHost=$(env_get "$webRoot" queue/amqp/host || true)
if [ -n "$amqpHost" ]; then
  amqpPort=$(env_get "$webRoot" queue/amqp/port || echo 5672); amqpUser=$(env_get "$webRoot" queue/amqp/user || true)
  amqpVhost=$(env_get "$webRoot" queue/amqp/virtualhost || echo /)
  if tcp_open "$amqpHost" "$amqpPort"; then pass "RabbitMQ reachable on $amqpHost:$amqpPort (vhost $amqpVhost, user $amqpUser)"; else fail "RabbitMQ configured ($amqpHost:$amqpPort) but not reachable"; fi
  [ "$amqpUser" = guest ] && warn "RabbitMQ user is 'guest' - use a dedicated user (./services.sh)"
  if _is_local "$amqpHost" && { command -v rabbitmqctl >/dev/null 2>&1 || [ -x /usr/sbin/rabbitmqctl ]; }; then
    amqpPw=$(env_get "$webRoot" queue/amqp/password || true)
    if sudo rabbitmqctl -q authenticate_user "$amqpUser" "$amqpPw" >/dev/null 2>&1; then pass "RabbitMQ login works for $amqpUser"; else fail "RabbitMQ rejects user $amqpUser with the password in env.php: ./services.sh --projectDir=$projectDir"; fi
  fi
  [ "$(env_get "$webRoot" cron_consumers_runner/cron_run || echo true)" = false ] \
    && info "cron_consumers_runner disabled - make sure queue consumers run another way (supervisor)" \
    || pass "Queue consumers started by cron (cron_consumers_runner)"
else warn "Queues use MySQL, not RabbitMQ - fine for small stores; ./services.sh adds RabbitMQ"; fi
envPerm=$(sudo stat -c '%a %U' app/etc/env.php 2>/dev/null)
case "${envPerm%% *}" in *[1-7]) warn "app/etc/env.php is readable by everyone ($envPerm) - it holds passwords: sudo chmod o-rwx app/etc/env.php" ;; *) pass "app/etc/env.php not world-readable ($envPerm)" ;; esac

# ---------------------------------------------------------------- Cron
section "Cron"
svc_check cron "cron daemon"
if sudo crontab -u www-data -l 2>/dev/null | grep -qF "$webRoot/bin/magento cron:run"; then pass "Magento cron installed in www-data's crontab"
else fail "Magento cron NOT installed: sudo -u www-data php $webRoot/bin/magento cron:install"; fi
lastRun=$(sudo -u www-data php -r '
  $e = @include $argv[1]; $c = $e["db"]["connection"]["default"] ?? null; if (!$c) exit(1);
  $h = $c["host"] ?? "localhost"; $port = null;
  if (strpos($h, ":") !== false) { [$h, $port] = explode(":", $h, 2); }
  $dsn = "mysql:host=$h;dbname=" . $c["dbname"] . ($port ? (is_numeric($port) ? ";port=$port" : ";unix_socket=$port") : "");
  try { $pdo = new PDO($dsn, $c["username"], $c["password"] ?? ""); } catch (Exception $x) { exit(2); }
  $t = ($e["db"]["table_prefix"] ?? "") . "cron_schedule";
  $v = $pdo->query("SELECT MAX(finished_at) FROM `$t` WHERE status = \"success\"")->fetchColumn();
  echo $v ? (time() - strtotime($v . " UTC")) : "never";' -- "$webRoot/app/etc/env.php" 2>/dev/null)
case "$lastRun" in
  never) warn "No cron job has finished successfully yet" ;;
  ''|*[!0-9-]*) info "Could not read cron_schedule from the DB" ;;
  *) if [ "$lastRun" -le 900 ]; then pass "Last successful cron job $((lastRun/60)) min ago"; else warn "Last successful cron job $((lastRun/60)) min ago - is cron running?"; fi ;;
esac

# ---------------------------------------------------------------- PHP
section "PHP"
cliVer=$(php_version)
case "$cliVer" in 8.2|8.3) pass "CLI PHP $cliVer (supported by 2.4.7)" ;; *) fail "CLI PHP $cliVer - Magento 2.4.7 needs 8.2 or 8.3" ;; esac
siteNginx="/etc/nginx/sites-available/$projectDir.conf"; siteApache="/etc/apache2/sites-available/$projectDir.conf"
if [ -f "$siteNginx" ]; then
  WEBSERVER=nginx; sapi=fpm; webVer=$(grep -oE 'php[0-9]+\.[0-9]+-fpm\.sock' "$siteNginx" | head -1 | grep -oE '[0-9]+\.[0-9]+')
elif [ -f "$siteApache" ]; then
  WEBSERVER=apache; sapi=apache2; webVer=$(ls /etc/apache2/mods-enabled/php*.load 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+')
else WEBSERVER=""; sapi=""; webVer=""; fi
if [ -n "$webVer" ]; then
  case "$webVer" in 8.2|8.3) pass "Web PHP $webVer ($sapi)" ;; *) fail "Web PHP $webVer ($sapi) - Magento 2.4.7 needs 8.2 or 8.3" ;; esac
  # Read the web SAPI's own php.ini + conf.d, not the CLI's
  iniOut=$(PHP_INI_SCAN_DIR="/etc/php/$webVer/$sapi/conf.d" "php$webVer" -c "/etc/php/$webVer/$sapi/php.ini" -r '
    foreach (["memory_limit","display_errors","expose_php","opcache.enable","opcache.memory_consumption","opcache.max_accelerated_files","opcache.validate_timestamps","realpath_cache_size"] as $k) echo $k, "=", ini_get($k), "\n";
    echo "xdebug=", extension_loaded("xdebug") ? 1 : 0, "\n";
    echo "opcache_loaded=", extension_loaded("Zend OPcache") ? 1 : 0, "\n";
    $need = ["bcmath","ctype","curl","dom","gd","hash","iconv","intl","mbstring","openssl","pdo_mysql","simplexml","soap","sockets","sodium","xsl","zip"];
    echo "missing=", implode(" ", array_filter($need, fn($x) => !extension_loaded($x))), "\n";' 2>/dev/null)
  ini() { echo "$iniOut" | awk -F= -v k="$1" '$1==k {sub(/^[^=]*=/, ""); print; exit}'; }
  ml=$(ini memory_limit); mlmb=$(to_mb "$ml")
  if [ "$mlmb" -lt 756 ]; then fail "memory_limit $ml - Magento needs at least 756M (2G recommended)"; elif [ "$mlmb" -lt 2048 ]; then warn "memory_limit $ml - 2G recommended"; else pass "memory_limit $ml"; fi
  case "$(ini display_errors)" in 1|On|on|stdout|stderr) fail "display_errors is on - errors (and paths) shown to visitors" ;; *) pass "display_errors off" ;; esac
  [ "$(ini xdebug)" = 1 ] && fail "Xdebug loaded in $sapi - slow and leaks internals: sudo phpdismod -s $sapi xdebug" || pass "Xdebug not loaded"
  if [ "$(ini opcache_loaded)" = 1 ] && [ "$(ini opcache.enable)" = 1 ]; then
    pass "OPcache enabled"
    [ "$(ini opcache.memory_consumption)" -ge 256 ] 2>/dev/null && pass "opcache.memory_consumption $(ini opcache.memory_consumption)M" || warn "opcache.memory_consumption $(ini opcache.memory_consumption)M - 512 recommended"
    [ "$(ini opcache.max_accelerated_files)" -ge 60000 ] 2>/dev/null && pass "opcache.max_accelerated_files $(ini opcache.max_accelerated_files)" || warn "opcache.max_accelerated_files $(ini opcache.max_accelerated_files) - 60000+ recommended (Magento has ~50k PHP files)"
    [ "$(ini opcache.validate_timestamps)" = 1 ] && info "opcache.validate_timestamps on (safe; turning it off is faster but every deploy then needs a PHP reload)"
  else fail "OPcache not enabled for $sapi"; fi
  case "$(ini expose_php)" in 1|On|on) warn "expose_php on - PHP version sent in X-Powered-By" ;; *) pass "expose_php off" ;; esac
  rc=$(to_mb "$(ini realpath_cache_size)"); [ "$rc" -ge 10 ] && pass "realpath_cache_size $(ini realpath_cache_size)" || warn "realpath_cache_size $(ini realpath_cache_size) - 10M recommended"
  miss=$(ini missing); [ -z "$miss" ] && pass "All required PHP extensions loaded" || fail "Missing PHP extensions for $sapi: $miss"
  info "Production PHP settings: ./services.sh --production writes /etc/php/$webVer/*/conf.d/90-magentokit.ini"
else warn "No Apache/Nginx site file for $projectDir - skipped web PHP checks"; fi

# ---------------------------------------------------------------- Services
section "Services"
if systemctl cat mysql >/dev/null 2>&1; then svc_check mysql "MySQL"; elif systemctl cat mariadb >/dev/null 2>&1; then svc_check mariadb "MariaDB"; else info "No local MySQL service (remote DB?)"; fi
if _is_local "$sHost"; then svc_check opensearch "OpenSearch"; fi
if [ "$WEBSERVER" = nginx ]; then svc_check nginx "Nginx"; svc_check "php$webVer-fpm" "PHP-FPM $webVer"; elif [ "$WEBSERVER" = apache ]; then svc_check apache2 "Apache"; fi
for s in "${REDIS_SERVERS[@]:0:1}"; do
  if _is_local "${s%%:*}"; then
    if systemctl cat valkey-server >/dev/null 2>&1 && systemctl is-active --quiet valkey-server; then svc_check valkey-server "Valkey"; else svc_check redis-server "Redis"; fi
  fi
done
for u in magentokit-redis-sessions magentokit-valkey-sessions; do systemctl cat "$u" >/dev/null 2>&1 && svc_check "$u" "Session instance ($u)"; done
if [ -n "$amqpHost" ] && _is_local "$amqpHost"; then svc_check rabbitmq-server "RabbitMQ"; fi

# ---------------------------------------------------------------- Web server + HTTP
section "Web server"
if [ "$WEBSERVER" = nginx ]; then
  [ -e "/etc/nginx/sites-enabled/$projectDir.conf" ] && pass "Nginx site enabled" || fail "Nginx site not enabled"
  if sudo nginx -t >/dev/null 2>&1; then pass "nginx -t OK"; else fail "nginx -t fails"; fi
  sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*server_tokens[[:space:]]+off' && pass "server_tokens off" || warn "Nginx sends its version: ./services.sh --production adds 'server_tokens off;' (or add it to the http block)"
elif [ "$WEBSERVER" = apache ]; then
  [ -e "/etc/apache2/sites-enabled/$projectDir.conf" ] && pass "Apache site enabled" || fail "Apache site not enabled"
  if sudo apache2ctl configtest >/dev/null 2>&1; then pass "apache2ctl configtest OK"; else fail "apache2ctl configtest fails"; fi
  # conf-enabled/ holds symlinks, read in name order after apache2.conf: the LAST ServerTokens wins
  lastTokens=$(cat /etc/apache2/apache2.conf /etc/apache2/conf-enabled/*.conf 2>/dev/null | grep -E '^[[:space:]]*ServerTokens[[:space:]]' | tail -1 | awk '{print $2}')
  [ "$lastTokens" = Prod ] && pass "ServerTokens Prod" || warn "Apache sends its version (ServerTokens ${lastTokens:-Full}): ./services.sh --production sets ServerTokens Prod, or edit conf-available/security.conf"
fi
if command -v curl >/dev/null 2>&1 && [ -n "$secureUrl$unsecureUrl" ]; then
  for url in $(printf '%s\n%s\n' "$unsecureUrl" "$secureUrl" | sort -u); do
    hostp="${url#*://}"; hostp="${hostp%%/*}"; port=80; [[ "$url" == https://* ]] && port=443
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 --resolve "${hostp%%:*}:$port:127.0.0.1" "$url" 2>/dev/null)
    case "$code" in 200|301|302) pass "$url answers HTTP $code" ;; 000) fail "$url: no answer (or TLS certificate invalid)" ;; *) fail "$url answers HTTP $code" ;; esac
  done
else info "curl not installed - skipped HTTP check"; fi
certHost="${secureUrl#*://}"; certHost="${certHost%%/*}"; certHost="${certHost%%:*}"
if [ -n "$certHost" ] && sudo test -f "$LE_LIVE/$certHost/fullchain.pem"; then
  end=$(sudo openssl x509 -enddate -noout -in "$LE_LIVE/$certHost/fullchain.pem" 2>/dev/null | cut -d= -f2)
  days=$(( ( $(date -d "$end" +%s 2>/dev/null || echo 0) - $(date +%s) ) / 86400 ))
  if [ "$days" -lt 7 ]; then fail "Certificate for $certHost expires in $days days - check: sudo certbot renew --dry-run"
  elif [ "$days" -lt 21 ]; then warn "Certificate for $certHost expires in $days days (renewal normally happens at 30) - check: sudo certbot renew --dry-run"
  else pass "Certificate for $certHost valid for $days more days"; fi
  if systemctl cat certbot.timer >/dev/null 2>&1; then svc_check certbot.timer "Certificate auto-renewal"; else warn "certbot.timer not found - make sure 'certbot renew' runs regularly"; fi
elif [[ "$secureUrl" == https://* ]]; then info "No Let's Encrypt certificate for $certHost on this machine (TLS elsewhere, e.g. a load balancer?) - ./ssl.sh gets one"; fi
if [ -n "$(ls -A pub/static/frontend 2>/dev/null)" ]; then pass "Static content deployed (pub/static/frontend)"; else fail "No static content in pub/static/frontend - run ./run.sh or setup:static-content:deploy"; fi

# ---------------------------------------------------------------- Files
section "Files and disk"
ww=$(sudo find "$webRoot" -xdev -perm -o+w ! -type l -print -quit 2>/dev/null)
[ -z "$ww" ] && pass "No world-writable files" || fail "World-writable files (e.g. $ww): sudo chmod -R o-w $webRoot"
notWww=$(sudo find "$webRoot" -xdev ! -user www-data -print 2>/dev/null | head -1)
[ -z "$notWww" ] && pass "All files owned by www-data" || warn "Files not owned by www-data (e.g. $notWww): sudo chown -R www-data:www-data $webRoot"
[ -f auth.json ] && warn "auth.json (repo.magento.com keys) in the project root - keep it in /var/www/.config/composer instead" || pass "No auth.json in the project root"
extra=$(cd pub && ls -1 *.php 2>/dev/null | grep -vxE 'index\.php|get\.php|static\.php|health_check\.php|cron\.php' | xargs)
[ -z "$extra" ] && pass "No unexpected PHP files in pub/" || warn "Unexpected PHP files in pub/ (web-reachable): $extra"
use=$(df -P "$webRoot" | awk 'NR==2 {gsub("%","",$5); print $5}')
if [ "$use" -ge 95 ]; then fail "Disk ${use}% full"; elif [ "$use" -ge 85 ]; then warn "Disk ${use}% full"; else pass "Disk ${use}% used"; fi
ls -d "$HOME/magento-backups/$projectDir-"* >/dev/null 2>&1 && info "Backups found in ~/magento-backups" || info "No backup in ~/magento-backups yet - uninstall.sh makes one; plan regular DB + media backups"

# ---------------------------------------------------------------- Summary
echo ""; echo "=========================================="
echo "  $projectDir: $NPASS passed, $NWARN warnings, $NFAIL failed"
echo "=========================================="
if [ "$NFAIL" -gt 0 ]; then echo "NOT READY: fix the FAIL items."; exit 1; fi
if [ "$STRICT" = true ] && [ "$NWARN" -gt 0 ]; then echo "NOT READY (--strict): fix or accept the WARN items."; exit 1; fi
echo "READY$( [ "$NWARN" -gt 0 ] && echo " (review the warnings)")"
exit 0
