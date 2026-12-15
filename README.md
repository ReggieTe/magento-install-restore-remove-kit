# Magento Install / Restore / Remove Kit

One set of scripts to install, uninstall, back up, restore and reinstall Magento 2, OpenMage, or an existing Git repo on Ubuntu / Debian, with Apache or Nginx.

| Task | Script | What it does |
|---|---|---|
| Fresh Magento 2 | `install-magento2.sh` | Magento 2.4.7-p3 from repo.magento.com, PHP 8.2 / 8.3, OpenSearch |
| Fresh OpenMage | `install-openmage.sh` | OpenMage LTS (Magento 1 fork), PHP 8.1+ (keeps the installed PHP), no OpenSearch |
| Existing repo | `install-existing.sh` | Clones a Git repo, `composer install`, `setup:upgrade`; never wipes the DB |
| Uninstall | `uninstall.sh` | Backs up first, then removes the site config, hosts entry, DB and files |
| Restore | `restore.sh` | Restores a backup on the same or another machine (backs up whatever it replaces first) |
| Reinstall | `reinstall.sh` | `uninstall.sh` (with backup), then `install.sh` |
| Site config | `site.sh` | Rewrites one project's Apache/Nginx site, e.g. to give it its own PHP version (Nginx) |
| Services | `services.sh` | Adds Redis/Valkey + RabbitMQ to an installed Magento 2 project, optionally switches it to production |
| HTTPS | `ssl.sh` | Let's Encrypt certificate for an installed project, site switched to HTTPS (installers: `--ssl=true`) |
| Go-live check | `preprod-check.sh` | Read-only pre-production checklist: PASS / WARN / FAIL per check, exit code for CI |
| Launcher | `install.sh` | Asks which mode, then calls the right script. No install/uninstall logic of its own |

Every script supports `--defaults` (non-interactive: use defaults, auto-confirm) and `--help`. Choose the web server with `--webServer=apache|nginx|auto`. For a live store add `--production` (Redis, RabbitMQ, production mode, cron, then a pre-production check), see [Mode 8](#mode-8-production).

> **Security note:** never commit `auth.json` or `bk/env.php` to Git. They contain private keys and DB passwords. Both are in `.gitignore`.

---

## Table of Contents

1. [Quick Start](#quick-start)
2. [Web UI and Terminal UI](#web-ui-and-terminal-ui)
3. [Files](#files)
4. [Common Flags](#common-flags)
5. [Web Server: Apache or Nginx](#web-server-apache-or-nginx)
6. [Mode 1: Fresh Magento 2](#mode-1-fresh-magento-2)
7. [Mode 2: Fresh OpenMage](#mode-2-fresh-openmage)
8. [Mode 3: Existing Repo](#mode-3-existing-repo)
9. [Mode 4: Both Fresh](#mode-4-both-fresh)
10. [Mode 5: Uninstall](#mode-5-uninstall)
11. [Mode 6: Restore](#mode-6-restore)
12. [Mode 7: Reinstall](#mode-7-reinstall)
13. [Mode 8: Production](#mode-8-production)
14. [Mode 9: Pre-production Check](#mode-9-pre-production-check)
15. [After Install](#after-install)
16. [Troubleshooting](#troubleshooting)
17. [File Structure](#file-structure)
18. [Scripts](#scripts)

The mode numbers match the launcher menu (`./install.sh` with no flags).

---

## Quick Start

```bash
chmod +x *.sh

# Interactive: asks everything
./install.sh

# Help, for any script
./install.sh --help
./install-magento2.sh --help
./install-openmage.sh --help
./install-existing.sh --help
./uninstall.sh --help
./restore.sh --help
./reinstall.sh --help
./site.sh --help
./services.sh --help
./ssl.sh --help
./preprod-check.sh --help
```

Run the scripts as a normal user with `sudo` rights, not with `sudo ./install.sh`: they call `sudo` themselves and run Composer and `bin/magento` as `www-data`.

### Prerequisites

- Ubuntu / Debian with `sudo` access.
- PHP is installed if missing. Magento 2 keeps an installed PHP 8.2 or 8.3 and otherwise installs 8.3. OpenMage keeps any installed PHP 8.1+ and otherwise installs 8.3.
- **Magento 2 only:** OpenSearch answering on `localhost:9200` (or `--searchHost` / `--searchPort`). The installer does not install OpenSearch.
- **Magento 2 only:** Magento Marketplace keys in `auth.json` next to the scripts. The installer copies it to `/var/www/.config/composer/auth.json` (the Composer home used by `www-data`) before `create-project`, and stops early if no keys are found:

```json
{
  "http-basic": {
    "repo.magento.com": {
      "username": "YOUR_PUBLIC_KEY",
      "password": "YOUR_PRIVATE_KEY"
    }
  }
}
```

---

## Web UI and Terminal UI

Browser UI (Python 3, no extra packages):

```bash
./install-web.sh                    # http://localhost:8000 - this machine only
./install-web.sh --port=8080        # another port
./install-web.sh --host=0.0.0.0     # reachable from the network (token still required)
```

The URL to open, including its `?token=...`, is printed when it starts. Every request needs that token, so other people on the network, and other websites open in your browser, can't run installs or uninstalls through it. Only use `--host=0.0.0.0` on a network you trust: the token is then the only protection.

Terminal menu (whiptail / dialog, falls back to plain prompts):

```bash
./ui.sh
```

Both run the same scripts as the command line, one job at a time, and show the log as it runs.

---

## Files

| File | What it does | PHP | Search | Document root | Install command |
|---|---|---|---|---|---|
| `install.sh` | Launcher only, routes to the others | — | — | — | — |
| `install-magento2.sh` | Fresh Magento 2.4.7-p3 | 8.2 / 8.3 | OpenSearch required | `<project>/pub` | `bin/magento setup:install` |
| `install-openmage.sh` | Fresh OpenMage LTS | 8.1+ (keeps installed) | None (MySQL search) | `<project>` | `install.php` |
| `install-existing.sh` | Clone an existing Git repo | installed PHP (8.3 if none) | Depends on the repo | `<project>/pub` for Magento 2 | `composer install` + `./run.sh` |
| `uninstall.sh` | Backup + delete | — | — | — | — |
| `restore.sh` | Restore a backup (same or another machine) | — | — | — | — |
| `reinstall.sh` | Uninstall + install | — | — | — | Calls `uninstall.sh` + `install.sh` |
| `site.sh` | Rewrite one project's site config / per-site PHP (Nginx) | chosen per site | — | — | — |
| `services.sh` | Redis/Valkey + RabbitMQ (+ production) for an installed Magento 2 project | installed | — | — | `setup:config:set` + `setup:upgrade` |
| `ssl.sh` | Let's Encrypt HTTPS for an installed project | — | — | — | `certbot certonly --webroot` |
| `preprod-check.sh` | Read-only go-live checklist for a Magento 2 project | — | — | — | — |
| `ui.sh` | Terminal menu (whiptail / dialog) | — | — | — | Calls the scripts above |
| `install-web.sh` + `web-ui.py` | Browser UI on `127.0.0.1:8000` (token required) | — | — | — | Calls the scripts above |
| `common.sh` | Shared helpers, sourced by the scripts | — | — | — | — |

---

## Common Flags

These flags work on the install scripts. Uninstall and restore have their own flags, see [Mode 5](#mode-5-uninstall) and [Mode 6](#mode-6-restore).

| Flag | Example | Description |
|---|---|---|
| `--defaults` | `--defaults` | Non-interactive: use all defaults, auto-confirm, no prompts |
| `--projectDir=NAME` | `--projectDir=myshop` | Project folder under `/var/www/html`, also the default DB name and host prefix |
| `--host=HOST` | `--host=myshop.local` | Host name. Default: `<project>.magento.com.local` |
| `--webServer=NAME` | `--webServer=nginx` | `apache`, `nginx` or `auto` (default), see [Web Server](#web-server-apache-or-nginx) |
| `--dbHost=HOST` | `--dbHost=localhost` | DB host |
| `--dbName=NAME` | `--dbName=myshop` | DB name. Default: same as `projectDir` |
| `--dbUser=USER` | `--dbUser=root` | DB user |
| `--dbPassword=PASS` | `--dbPassword=Secret123` | DB password |
| `--adminFirstname=NAME` | `--adminFirstname=Admin` | Admin first name |
| `--adminLastname=NAME` | `--adminLastname=User` | Admin last name |
| `--adminEmail=EMAIL` | `--adminEmail=admin@example.com` | Admin email |
| `--adminUser=USER` | `--adminUser=admin` | Admin username |
| `--adminPassword=PASS` | `--adminPassword=admin123` | Admin password |
| `--language=CODE` | `--language=en_US` | Language |
| `--currency=CODE` | `--currency=USD` | Currency |
| `--timezone=TZ` | `--timezone=America/Chicago` | Timezone |
| `--useRewrites=1/0` | `--useRewrites=1` | Use rewrites (Magento 2 only) |
| `--local=true/false` | `--local=false` | Local mode, disables 2FA (Magento 2 only) |
| `--sampledata=true/false` | `--sampledata=false` | Install sample data |
| `--searchHost=HOST` | `--searchHost=localhost` | OpenSearch host (Magento 2 only) |
| `--searchPort=PORT` | `--searchPort=9200` | OpenSearch port (Magento 2 only) |
| `--repoUrl=URL` | `--repoUrl=https://github.com/your-org/your-repo.git` | Existing repo only |
| `--branch=BRANCH` | `--branch=main` | Existing repo only |
| `--envFile=PATH` | `--envFile=bk/env.php` | Existing repo only: `env.php` to copy, or `skip` |
| `--skipComposer` | `--skipComposer` | Existing repo only: skip `composer install` |
| `--skipDbCreate` | `--skipDbCreate` | Existing repo only: skip creating the DB |
| `--skipVhost` | `--skipVhost` | Existing repo only: skip web server, site config and hosts entry |
| `--adminPath=NAME` | `--adminPath=backoffice` | Admin URL path (Magento 2 fresh). Default `admin`; with `--production` `admin_<random>` |
| `--production` | `--production` | Magento 2 / existing repo: production setup, see [Mode 8](#mode-8-production) |
| `--cacheServer=NAME` | `--cacheServer=valkey` | `redis`, `valkey` or `none` for cache, full-page cache and sessions. Default `redis` with `--production`, else `none` |
| `--redisHost=HOST` / `--redisPort=PORT` / `--redisPassword=PASS` | `--redisPort=6379` | Redis/Valkey server. Default `127.0.0.1:6379`, no password |
| `--redisCacheDb=N` / `--redisPageDb=N` / `--redisSessionDb=N` | `--redisCacheDb=3` | Redis DB numbers, default `0` / `1` / `2`. Give each project on one server its own three |
| `--redisSessionHost=HOST` / `--redisSessionPort=PORT` | `--redisSessionPort=6380` | Sessions server. Default: own instance on `6380` with `--production` and a local Redis, else the cache server |
| `--redisMaxMemory=SIZE` | `--redisMaxMemory=2gb` | Cache instance memory, when the kit installs Redis/Valkey. Default RAM/4 |
| `--ssl=true/false` | `--ssl=true` | HTTPS with Let's Encrypt. `--host` must be a public domain pointing at this server |
| `--sslEmail=EMAIL` | `--sslEmail=you@example.com` | Email for Let's Encrypt expiry notices (default: `--adminEmail`) |
| `--sslStaging` | `--sslStaging` | Let's Encrypt test CA (untrusted certificate, no rate limits) |
| `--rabbitmq=true/false` | `--rabbitmq=true` | Message queues on RabbitMQ. Default `true` with `--production`, else `false` (MySQL queue) |
| `--amqpHost=HOST` / `--amqpPort=PORT` | `--amqpHost=localhost` | RabbitMQ server. Default `localhost:5672` (installed locally) |
| `--amqpVhost=NAME` / `--amqpUser=USER` / `--amqpPassword=PASS` | `--amqpUser=shop` | RabbitMQ vhost and user. Default: both named after the project, random password |
| `--platform=NAME` | `--platform=magento2` | Launcher only: `magento2`, `openmage`, `existing` or `both` |
| `--m2Project=NAME` | `--m2Project=shop-m2` | Launcher with `--platform=both` only: Magento 2 project name |
| `--omProject=NAME` | `--omProject=shop-om` | Launcher with `--platform=both` only: OpenMage project name |

**Priority:** CLI flag > interactive answer > default. With `--defaults` a CLI flag still wins; everything else uses its default without asking.

---

## Web Server: Apache or Nginx

Every installer, `restore.sh`, `site.sh` and both UIs take `--webServer=apache|nginx|auto` (default `auto`).

- `auto` uses the server that is running, else the one installed, else **Apache**. On a bare machine, `restore.sh` uses whichever server the backup's site config was written for.
- The installers stop early if the *other* server is running (both want port 80): pass its flag, or stop it first (`sudo systemctl disable --now apache2` or `nginx`).

| | Apache | Nginx |
|---|---|---|
| PHP | `libapache2-mod-php<ver>` | `php<ver>-fpm` (socket `/run/php/php<ver>-fpm.sock`) |
| Site file | `/etc/apache2/sites-available/<project>.conf` + `a2ensite` | `/etc/nginx/sites-available/<project>.conf` + link in `sites-enabled/` |
| Magento 2 | `DocumentRoot <project>/pub`, `.htaccess` rules | `set $MAGE_ROOT <project>;` + Magento's own `nginx.conf.sample` (from the project or `vendor/magento/magento2-base`), copied to `/etc/nginx/magentokit/<project>.nginx.conf.sample` with PHP pointed at the site's own upstream `fastcgi_backend_<project>` (defined in the site file) |
| OpenMage | `DocumentRoot <project>` | `root <project>;` with the usual Magento 1 rules: `/app`, `/lib`, `/var`, `/shell`, dot-files etc. denied, everything else routed to `index.php` |
| Logs | `/var/log/apache2/` | `/var/log/nginx/<project>.access.log` / `.error.log` |

Every site change is checked (`apache2ctl configtest` / `nginx -t`) before reloading. If the check fails, the new site is disabled again so the server keeps running.

### PHP per site (Nginx)

Each Nginx site talks to its own PHP-FPM socket (`/run/php/php<ver>-fpm.sock`), so sites on one machine can run different PHP versions. A site starts on the CLI PHP that was current when it was installed or restored. To change one site:

```bash
./site.sh --projectDir=shop-a --php=8.2     # installs php8.2-fpm + extensions if needed, rewrites only this site
./site.sh --projectDir=shop-a               # rewrite with the current PHP, e.g. after a Magento upgrade
```

- `bin/magento` and cron still use the CLI PHP. For a site on another version, run `php8.2 bin/magento ...`.
- With Apache (mod_php) there is one PHP version for all sites, and `site.sh` refuses a different `--php`.
- Sites created by an earlier version of the kit use the shared `/etc/nginx/conf.d/magentokit-fastcgi.conf` upstream. Running `site.sh` once on them switches them to their own.

---

## Mode 1: Fresh Magento 2

### When to use

You want a brand new Magento 2 store from scratch, with no existing code: modern API, GraphQL, PWA, MSI and long-term support.

### Defaults

| Setting | Default |
|---|---|
| Project dir / DB name | `test` |
| Host | `<project>.magento.com.local` |
| URL | `http://<host>/` |
| DB host / user / password | `localhost` / `root` / `Magento_2` |
| Admin | `admin` / `admin123` / `admin@your-domain.com` / `Admin User` |
| Language / currency / timezone | `en_US` / `USD` / `America/Chicago` |
| Use rewrites | `1` |
| Local mode (disables 2FA) | `true` |
| Sample data | `true` |
| Start OpenSearch | `true` |
| OpenSearch | `localhost:9200` |
| PHP | installed 8.2 / 8.3, else `8.3` |
| Admin path | `admin` (`admin_<random>` with `--production`) |
| Production | `false`. With `--production`: local mode, sample data `false`; Redis + RabbitMQ on, see [Mode 8](#mode-8-production) |

### Usage

```bash
# Interactive: choose 1 in the launcher
./install.sh

# Non-interactive, all defaults
./install.sh --defaults --platform=magento2

# Non-interactive with overrides
./install.sh --defaults --platform=magento2 \
  --projectDir=myshop \
  --dbPassword=MySecret123 \
  --adminUser=admin \
  --adminPassword=admin123

# Nginx instead of Apache
./install.sh --defaults --platform=magento2 --webServer=nginx

# Direct, bypassing the launcher
./install-magento2.sh --defaults --projectDir=myshop
./install-magento2.sh --projectDir=myshop --dbPassword=Secret123
```

### What it does, step by step

1. **Early checks** (before anything is installed or changed):
   - `sudo` exists, else abort.
   - If `/var/www/html/<project>` already exists: interactive mode asks before deleting it (no backup is made); `--defaults` stops with an error instead. Use `--reinstall` or `uninstall.sh` to back it up first.
   - `auth.json` with repo.magento.com keys is found, else stop.
   - OpenSearch: if `<searchHost>:<searchPort>` answers, fine. Else if the `opensearch` service exists and `startOpenSearch=true`, it is started later. Otherwise the script stops; it does not install OpenSearch (that varies by OS).
2. **Confirm:** interactive mode prints all settings and asks `Proceed? (y/n) [y]`. `--defaults` proceeds.
3. **Pre-flight** (install if missing, skip if present):
   - `apt-get update`.
   - **PHP:** keeps an installed 8.2 or 8.3. Anything else, or no PHP, installs 8.3 from `ppa:ondrej/php` and switches `update-alternatives` to it.
   - **PHP extensions:** checks each with `php -m` and installs only the missing ones: `bcmath`, `ctype`, `curl`, `dom`, `gd`, `hash`, `iconv`, `intl`, `mbstring`, `openssl`, `pdo_mysql`, `simplexml`, `soap`, `sodium`, `xsl`, `zip` (e.g. `dom` → `php8.3-xml`, `pdo_mysql` → `php8.3-mysql`). Prints `[SKIP]` or `[INSTALL]` for each.
   - **Composer:** installed from `getcomposer.org/installer` to `/usr/local/bin/composer` if missing.
   - **Web server:** Apache + `libapache2-mod-php<ver>`, or Nginx + `php<ver>-fpm`, see [Web Server](#web-server-apache-or-nginx).
   - **MySQL:** `mysql-server` if missing, then `enable` + `start`.
   - **Other tools:** `git`, `unzip`, `zip`.
   - **Redis/Valkey and RabbitMQ**, if chosen (see [Mode 8](#mode-8-production)).
4. **Hosts:** if the exact host name is not in `/etc/hosts` yet (whole-name match, so `test` is not confused with `mytest`), backs up `/etc/hosts` to `/etc/hosts.magentokit-<timestamp>.bak` and appends `127.0.0.1 <host>`.
5. **Database:** `CREATE DATABASE IF NOT EXISTS` with the name backticked, so names like `my-project` work. An existing DB is not dropped. The password goes to MySQL through a temporary option file, not the command line.
6. **Create project:** as `www-data`, with its own Composer home holding `auth.json`:

   ```bash
   sudo -u www-data env COMPOSER_HOME=/var/www/.config/composer \
     php -d xdebug.mode=off "$(command -v composer)" create-project --no-interaction \
     --repository-url=https://repo.magento.com/ \
     magento/project-community-edition=2.4.7-p3 /var/www/html/<project>
   ```

   With sample data, `auth.json` is copied into the project root only while `sampledata:deploy` runs (it reads it there), then removed.
7. **Site config:** written now, because the Nginx site includes the project's `nginx.conf.sample`, which `create-project` just made. For Apache:

   ```apache
   <VirtualHost *:80>
       ServerAdmin webmaster@localhost
       DocumentRoot /var/www/html/<project>/pub
       ServerName <host>
       <Directory /var/www/html/<project>>
           Options FollowSymlinks
           AllowOverride All
           Require all granted
       </Directory>
       ErrorLog ${APACHE_LOG_DIR}/error.log
       CustomLog ${APACHE_LOG_DIR}/access.log combined
   </VirtualHost>
   ```

   Then `a2ensite`, `a2enmod rewrite`, config test and reload. For Nginx, see [Web Server](#web-server-apache-or-nginx).
8. **Permissions:** `chown -R www-data:www-data`, `g+w` on files and `g+ws` on folders under `var generated vendor pub/static pub/media app/etc`, `chmod u+x bin/magento`. Never `chmod 777`.
9. **Magento install:** if OpenSearch isn't answering yet, starts it and waits up to 60 s (stops if it never comes up). Then, as `www-data`:

   ```bash
   php bin/magento setup:install --base-url=... --db-host=... --db-name=... \
     --db-user=... --db-password=... --admin-firstname=... --admin-lastname=... \
     --admin-email=... --admin-user=... --admin-password=... --language=... \
     --currency=... --timezone=... --use-rewrites=... \
     --search-engine=opensearch --opensearch-host=... --opensearch-port=...
   ```

   plus `--backend-frontname=<adminPath>` and, when chosen, the Redis (`--cache-backend`, `--page-cache`, `--session-save`) and RabbitMQ (`--amqp-*`) options. Every value is quoted, so names and passwords with spaces work.
10. **Local mode:** if `local=true`, disables `Magento_AdminAdobeImsTwoFactorAuth` and `Magento_TwoFactorAuth`.
11. **Sample data:** if `sampledata=true`, runs `sampledata:deploy` + `setup:upgrade`.
12. **`run.sh`:** writes a rebuild script in the project root (`chmod +x`, owned by `www-data`):

    ```bash
    #!/bin/bash
    set -e
    cd "$(dirname "$0")"
    sudo -u www-data php bin/magento setup:upgrade
    sudo -u www-data php bin/magento setup:di:compile
    sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB
    sudo -u www-data php bin/magento cache:clean
    sudo -u www-data php bin/magento cache:flush
    for d in var pub generated; do if [ -d "$d" ]; then sudo chmod -R g+w "$d"; fi; done
    ```

    With `--production`, `run.sh` puts the store in maintenance mode while it builds, and leaves it there if a step fails.
13. **Final build:** `deploy:mode:set developer` + `./run.sh`, then permissions again. With `--production` instead: production PHP settings, `deploy:mode:set production`, indexers on schedule, `cron:install`, then `preprod-check.sh` (see [Mode 8](#mode-8-production)).
14. **Done:** prints the store URL, the admin URL (with the admin path) and `User: <adminUser> (password as entered)`, and `cd <webRoot> && ./run.sh` for rebuilds.

---

## Mode 2: Fresh OpenMage

### When to use

You want lighter, cheaper hosting, you have Magento 1 extensions, you don't want OpenSearch / Elasticsearch, and you don't need Magento 2's GraphQL / PWA.

### Differences from Magento 2

| | Magento 2.4.7-p3 | OpenMage LTS |
|---|---|---|
| Base | Magento 2 | Fork of Magento 1.9 |
| PHP | 8.2 / 8.3 | 8.1+ (keeps whatever 8.1+ is installed) |
| Search | OpenSearch required | None, MySQL search |
| Install command | `bin/magento setup:install` | Web installer or `install.php` CLI |
| Composer package | `magento/project-community-edition` | `openmage/magento-lts` |
| Sample data | `sampledata:deploy` | Separate sample data installer |
| Admin 2FA | Yes | No |
| `bin/magento` commands | Yes | No: Admin / `shell/` scripts |
| Document root | `<project>/pub` | `<project>` (project root) |

You cannot just swap the package name in the Magento 2 script: the install command, PHP version, site config and search requirements all differ.

### Defaults

| Setting | Default |
|---|---|
| Project dir | `openmage` |
| Host | `<project>.magento.com.local` |
| DB name | same as `projectDir` |
| DB host / user / password | `localhost` / `root` / `Magento_2` |
| Admin | `admin` / `admin123` |
| Language / currency / timezone | `en_US` / `USD` / `America/Chicago` |
| Sample data | `true` |
| PHP | installed PHP if 8.1+, else `8.3` |

### Usage

```bash
# Interactive: choose 2
./install.sh

# Non-interactive
./install.sh --defaults --platform=openmage

# With overrides
./install.sh --defaults --platform=openmage \
  --projectDir=openmage \
  --dbPassword=MySecret123

# Direct
./install-openmage.sh --defaults --projectDir=openmage
```

### What it does, step by step

1. **Pre-flight:** same pattern as Magento 2, but any installed PHP 8.1+ is kept (so a Magento 2 site on the same machine keeps its 8.2 / 8.3). Extensions checked: `bcmath`, `curl`, `gd`, `intl`, `mbstring`, `pdo_mysql`, `soap`, `xsl`, `zip`, `openssl`, `hash`, `dom`, `simplexml`. No OpenSearch check: prints `[INFO] OpenMage does NOT need OpenSearch - skipping`.
2. **Hosts:** same as Magento 2.
3. **DB:** `CREATE DATABASE IF NOT EXISTS`.
4. **Create project:** `composer create-project openmage/magento-lts <webRoot> --no-dev`, as `www-data`.
5. **Site config:** written after `create-project`. The document root is `/var/www/html/<project>`, not `/pub`: OpenMage's `index.php` is in the project root.
6. **Permissions:** `chown -R www-data:www-data`, `chmod -R g+w var/ media/ app/etc/`.
7. **Install:** with the CLI installer, not `bin/magento`:

   ```bash
   sudo -u www-data php -f install.php -- \
     --license_agreement_accepted "yes" \
     --locale "en_US" \
     --timezone "America/Chicago" \
     --default_currency "USD" \
     --db_host "localhost" \
     --db_name "openmage" \
     --db_user "root" \
     --db_pass "Magento_2" \
     --url "http://openmage.magento.com.local/" \
     --use_rewrites "yes" \
     --use_secure "no" \
     --secure_base_url "" \
     --use_secure_admin "no" \
     --admin_firstname "Admin" \
     --admin_lastname "User" \
     --admin_email "admin@your-domain.com" \
     --admin_username "admin" \
     --admin_password "admin123"
   ```

8. **Sample data:** if enabled, tries `php -f shell/openmage-sample-data.php -- install`, else tells you to install it by hand.
9. **Done:** prints the store and admin URLs.

---

## Mode 3: Existing Repo

### When to use

You already have a Git repo with Magento code. You want to clone it, install dependencies, copy config and build, without a fresh install. A second run updates; it never wipes.

### Defaults

| Setting | Default |
|---|---|
| Project dir | `my-project` |
| Repo URL | `https://github.com/your-org/your-repo.git` |
| Branch | `main` (falls back to `master`) |
| Host | `<project>.magento.com.local` |
| DB host / user / password | `localhost` / `root` / `Magento_2` |
| DB name | same as `projectDir` |
| Env file | `bk/env.php` (relative to the script folder; `skip` / `none` to skip) |
| Skip Composer / DB create / site config | `false` |
| PHP | installed PHP, else `8.3` |

### Usage

```bash
# Interactive: choose 3
./install.sh

# Non-interactive
./install.sh --defaults --platform=existing \
  --projectDir=my-project \
  --repoUrl=https://github.com/your-org/your-repo.git \
  --branch=main \
  --envFile=bk/env.php

# Direct
./install-existing.sh --defaults --projectDir=my-project

# Second run: does NOT delete; fetches, composer install, ./run.sh
./install-existing.sh --defaults --projectDir=my-project

# Skip parts
./install-existing.sh --defaults --projectDir=my-project --skipComposer
./install-existing.sh --defaults --projectDir=my-project --envFile=skip
```

### What it does, step by step

1. **Pre-flight:** keeps the installed PHP (installs 8.3 if there is none), extensions, Composer, MySQL, Git, Unzip. Installs the web server unless `--skipVhost`. Does not require OpenSearch, but starts it if present.
2. **Hosts:** adds `127.0.0.1 <host>` unless `--skipVhost`.
3. **DB:** `CREATE DATABASE IF NOT EXISTS`. Never drops or wipes an existing DB. Skipped with `--skipDbCreate`.
4. **Clone or update:**
   - **Branch:** checks the exact branch with `git ls-remote --exit-code --heads <repoUrl> refs/heads/<branch>`. If it doesn't exist, warns and tries `master`, then `main`. If none can be read, stops (wrong URL or no access).
   - **`<webRoot>/.git` exists:** fetches `origin/<branch>`, checks it out and fast-forwards (`git merge --ff-only`). If the local branch has diverged, it stops and asks you to resolve it by hand. Nothing is deleted.
   - **`<webRoot>` exists but is not a Git repo:** interactive mode asks `Delete it? (y/n) [n]`; `--defaults` stops with an error instead of deleting.
   - **`<webRoot>` missing:** clones into a temporary folder, then moves it into place and hands it to `www-data`.
   - Network access (clone / fetch) runs as **you**, so your SSH keys and credential helper work for private repos. For updates, `www-data` fetches directly when it can (public repos); otherwise the script fetches as you into a temporary bare copy and `www-data` fetches from that.
   - Sets `git config core.fileMode false` in the project, so permission changes don't show up as modified files.
5. **`run.sh`:**
   - If `run.sh` exists next to the scripts, copies it into the project.
   - Else if the project already has `run.sh`, keeps it.
   - Else writes the default `run.sh` (same as Magento 2).
   - Then `chmod +x`, owned by `www-data`.
6. **`env.php`:**
   - `--envFile=skip` / `none` / empty: skipped.
   - Else if `<script folder>/<envFile>` exists (e.g. `bk/env.php`), copies it to `app/etc/env.php` (creating `app/etc` if needed).
   - Else if `<envFile>` exists relative to the current folder, copies it.
   - Else if the repo already has `app/etc/env.php`, keeps it (`[SKIP]`).
   - Else warns `env.php not found`: the project then needs an `env.php` or `setup:install` by hand.
7. **`auth.json`:** if it exists next to the scripts, it is installed into `www-data`'s Composer home (`/var/www/.config/composer`), never into the Git checkout, so it can't be committed by accident.
8. **Permissions:** same as Magento 2. Never `chmod 777`.
9. **Composer install:** unless `--skipComposer`, `composer install --no-interaction --optimize-autoloader` as `www-data`, with `xdebug.mode=off`.
10. **Site config:** unless `--skipVhost`, written after `composer install`. Magento 2 or OpenMage is detected from the project's files.
11. **Redis / RabbitMQ** (if chosen, Magento 2 only): written into `app/etc/env.php` with `bin/magento setup:config:set`. Needs an `env.php` (from `--envFile` or the repo).
12. **Build:** runs `./run.sh` (which uses `sudo -u www-data` for each command), then `deploy:mode:set developer` (best effort), `cache:clean`, `cache:flush`. With `--production`: `setup:upgrade`, then the production steps of [Mode 8](#mode-8-production) and the pre-production check.
13. **Done:** prints the store and admin URLs, `cd <webRoot> && ./run.sh` for rebuilds, and the update commands.

### Update workflow

```bash
cd /var/www/html/my-project
git pull
composer install
./run.sh

# Or just re-run the installer, which does all three:
./install-existing.sh --defaults --projectDir=my-project
```

---

## Mode 4: Both Fresh

Installs Magento 2 and OpenMage one after the other, as two separate projects.

```bash
./install.sh --defaults --platform=both
./install.sh --defaults --platform=both --m2Project=shop-m2 --omProject=shop-om
# Result (default names): http://magento2.magento.com.local and http://openmage.magento.com.local
```

Calls `install-magento2.sh --projectDir=<m2Project>` (default `magento2`), then `install-openmage.sh --projectDir=<omProject>` (default `openmage`).

- `--projectDir`, `--host` and `--dbName` are refused with `both`: they would make the two installs share one folder and DB.
- The two names must differ.
- Interactive mode asks for both names.

---

## Mode 5: Uninstall

### When to use

You want to remove a project completely (files, site config, hosts entry, DB), with a backup first so you can restore it if you made a mistake.

### Backup is on by default

Use `--noBackup` to skip it. That is dangerous: interactive mode asks you to type `YES`.

### Usage

```bash
# Via the launcher
./install.sh --uninstall --projectDir=my-project
./install.sh --uninstall --defaults --projectDir=my-project

# Direct
./uninstall.sh --projectDir=my-project
./uninstall.sh --defaults --projectDir=my-project
./uninstall.sh --help
```

### Flags

| Flag | Effect |
|---|---|
| `--projectDir=NAME` | **Required:** which project to remove |
| `--host=HOST` | Host to remove (default `<project>.magento.com.local`) |
| `--dbName=NAME` | DB to drop (default: same as `projectDir`) |
| `--dbHost=HOST` | DB host (default `localhost`) |
| `--dbUser=USER` / `--dbPassword=PASS` | DB credentials (default `root` / `Magento_2`) |
| `--keepDb` | Don't drop the DB; the backup contains files only |
| `--keepFiles` | Don't delete the files; the backup contains the DB only |
| `--keepVhost` | Don't remove the site config |
| `--keepHosts` | Don't remove the hosts entry |
| `--backupDir=PATH` | Where the backup goes (default `~/magento-backups`) |
| `--noBackup` | Skip the backup: files and DB are lost for good. Interactive mode asks for `YES` |
| `--removeCert` | Also delete the host's Let's Encrypt certificate (kept by default) |
| `--defaults` | No prompts, auto-confirm |

### What it does, step by step

1. **Confirm:**
   - `projectDir` is required. Interactive mode asks for it; `--defaults` stops with an error.
   - Prints a summary: project folder, site config, hosts entry, DB, backup path.
   - Interactive mode asks you to type the project name exactly (`y` is not enough). `--defaults` proceeds with `[AUTO] Proceeding without confirmation`.
2. **Backup first, before anything is deleted:**
   - Backup folder: `<backupDir>/<project>-YYYYMMDD-HHMMSS`, e.g. `~/magento-backups/my-project-20261214-101500/`. The default `~/magento-backups` survives reboots (unlike `/tmp`); the folder is owned by you and mode 700.
   - **Files** (unless `--keepFiles`):

     ```bash
     sudo tar -czf <backupPath>/files.tar.gz \
       --exclude="<project>/var/cache" \
       --exclude="<project>/var/page_cache" \
       --exclude="<project>/var/session" \
       --exclude="<project>/generated" \
       --exclude="<project>/pub/static" \
       -C /var/www/html <project>
     ```

     The excluded folders are rebuilt by `./run.sh` and can be gigabytes. Code, media and `app/etc/env.php` are included.
   - **DB** (unless `--keepDb`, and only if the DB exists): `mysqldump` through the MySQL option file, gzipped to `db.sql.gz`. The dump must end with the `Dump completed` marker.
   - **Portable copies:** `files.zip` and `db.zip` for Windows / other machines.
   - **Config:** the site config as `vhost.conf`, and `app/etc/env.php` as `env.php`.
   - **`RESTORE.txt`:** what the backup holds, `Webserver: apache|nginx`, the `restore.sh` commands, and manual commands for Apache and for Nginx.
   - If `files.tar.gz` or `db.sql.gz` can't be created, the script stops and **deletes nothing**. A failed `.zip` copy is only a warning.
   - With `--noBackup`: prints `[WARN] Backup SKIPPED (--noBackup) - files + DB will be lost forever!` and, in interactive mode, asks you to type `YES`.
3. **Delete, only after the backup:**
   - **Cron** (unless both `--keepFiles` and `--keepDb`): removes this project's block from `www-data`'s crontab (`#~ MAGENTO START ... END` blocks and any other line mentioning the project folder). The old crontab is saved in the backup as `crontab.txt`.
   - **RabbitMQ** (unless `--keepDb`): if `env.php` points at a RabbitMQ on this machine, deletes the project's vhost (with its queues) and user. The default vhost `/` and the `guest` user are never touched; a remote RabbitMQ is left alone. Redis/Valkey data is not touched (cache, sessions only).
   - **Site config** (unless `--keepVhost`): disables and deletes the project's Apache and/or Nginx site (whichever exist), then reloads that server.
   - **Hosts** (unless `--keepHosts`): removes only lines that are exactly `127.0.0.1 <host>` (the ones the installers add), after a timestamped backup of `/etc/hosts`. Other hosts such as `my<host>` are never touched; if the host shares a line with others, it warns instead of editing it.
   - **DB** (unless `--keepDb`): `DROP DATABASE IF EXISTS`.
   - **Files** (unless `--keepFiles`): `rm -rf /var/www/html/<project>`.
4. **Done:** prints `UNINSTALL DONE: <project>`, the backup path and its contents, and the reinstall command.

### Examples

```bash
# Default: back up, then uninstall
./install.sh --uninstall --projectDir=my-project
./uninstall.sh --defaults --projectDir=my-project

# Keep the DB, delete files + site config (re-clone but keep data)
./install.sh --uninstall --projectDir=my-project --keepDb

# Keep the files, delete DB + site config
./install.sh --uninstall --projectDir=my-project --keepFiles

# Custom backup location
./install.sh --uninstall --projectDir=my-project --backupDir=/home/user/backups

# Skip the backup (dangerous)
./install.sh --uninstall --projectDir=my-project --noBackup

# Uninstall the default Magento 2 fresh install
./install.sh --uninstall --defaults --projectDir=test
```

### What the backup contains

```text
~/magento-backups/my-project-20261214-101500/
  files.tar.gz   <- code + media + app/etc, WITHOUT var/cache, var/page_cache, var/session, generated, pub/static
  files.zip      <- the same, as zip (Windows / portable)
  db.sql.gz      <- full DB dump, gzipped
  db.zip         <- the same, as zip
  vhost.conf     <- Apache or Nginx site config (RESTORE.txt says which)
  env.php        <- DB credentials + config (incl. Redis / RabbitMQ settings)
  crontab.txt    <- www-data's crontab before the project's cron was removed (if it had any)
  RESTORE.txt    <- what's inside + restore commands
```

---

## Mode 6: Restore

Restores a backup made by `uninstall.sh`, on the same or another machine.

### Usage

```bash
# A backup folder from uninstall.sh
./restore.sh --backup=~/magento-backups/my-project-20261214-101500

# A single archive, into another project name, no prompts
./restore.sh --defaults --backup=/tmp/my-project-backup.zip --projectDir=my-project

# Replace an existing project (it is backed up first)
./restore.sh --backup=~/magento-backups/my-project-20261214-101500 \
  --projectDir=my-project --dbPassword=NewPass123 --force

# Via the launcher
./install.sh --restore --backup=~/magento-backups/my-project-20261214-101500
```

### Flags

| Flag | Effect |
|---|---|
| `--backup=PATH` | Backup folder, or a single `.tar.gz` / `.zip` / `.sql.gz` file |
| `--projectDir=NAME` | Project to restore to (default: from the backup folder name) |
| `--host=HOST` | Host (default: the backup's host from `RESTORE.txt`, else `<project>.magento.com.local`) |
| `--dbName=NAME` | DB name (default: same as `projectDir`) |
| `--dbHost=HOST` / `--dbUser=USER` / `--dbPassword=PASS` | DB connection (default `localhost` / `root` / `Magento_2`) |
| `--skipDb` / `--skipFiles` / `--skipVhost` | Skip that part |
| `--skipBuild` | Skip `setup:upgrade` + `di:compile` + static content deploy |
| `--force` | Replace an existing project / DB without asking (it is backed up first) |
| `--backupDir=PATH` | Where that pre-restore backup goes (default `~/magento-backups`) |
| `--webServer=NAME` | `apache`, `nginx` or `auto` |
| `--cacheServer=NAME` | `redis` or `valkey`: what to install if the restored `env.php` uses Redis on this machine and nothing answers (default `redis`) |
| `--defaults` | No prompts |

### How it works

- If the target folder or DB already exists, restore asks (interactive) or needs `--force` (`--defaults`). Either way the current files and DB are **backed up first** with `uninstall.sh` into `~/magento-backups` (or `--backupDir`). If that backup fails, nothing is replaced.
- **Site config:** if the backup's `vhost.conf` is for the same server as this machine, it is reused, with paths, host and PHP-FPM socket rewritten for the new project. Otherwise a new site is written for this machine's server.
- `env.php` is updated with the new DB connection details.
- **Base URLs** (Magento 2, after the rebuild): set to `https://<host>/` if this machine has a Let's Encrypt certificate for the host, else `http://<host>/`, when the restored DB says something else (another host, or HTTPS without a certificate here).
- **Site config:** a config the kit wrote is regenerated for this machine (HTTPS if the certificate is here); a hand-written one is reused unless it points at certificates this machine doesn't have.
- **Redis / RabbitMQ:** if the restored `env.php` uses Redis/Valkey or RabbitMQ on this machine and nothing answers, they are installed first (RabbitMQ gets the vhost, user and password from `env.php`), because `setup:upgrade` fails without them. A remote server that doesn't answer is reported as an error.
- **Cron is not installed** for a production backup: a copy (staging, test) would otherwise send real customer emails. On the live server run `sudo -u www-data php bin/magento cron:install`.
- If any step failed, the failures are listed at the end and the exit code is 1.

### Manual restore

The same commands are in each backup's `RESTORE.txt`. For Apache:

```bash
B=~/magento-backups/my-project-20261214-101500
sudo tar -xzf $B/files.tar.gz -C /var/www/html/
sudo mysql -u root -p -e 'CREATE DATABASE IF NOT EXISTS `my-project`;'
zcat $B/db.sql.gz | sudo mysql -u root -p my-project
sudo cp $B/vhost.conf /etc/apache2/sites-available/my-project.conf
sudo a2ensite my-project.conf && sudo systemctl reload apache2
echo "127.0.0.1       my-project.magento.com.local" | sudo tee -a /etc/hosts
sudo cp $B/env.php /var/www/html/my-project/app/etc/env.php
```

For Nginx, replace the two site-config lines with:

```bash
sudo cp $B/vhost.conf /etc/nginx/sites-available/my-project.conf
sudo ln -s /etc/nginx/sites-available/my-project.conf /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
```

---

## Mode 7: Reinstall

Reinstall = backup + uninstall + install, in one command.

### Usage

```bash
# Via the launcher
./install.sh --reinstall --platform=existing --projectDir=my-project
./install.sh --reinstall --defaults --platform=magento2 --projectDir=test

# Direct
./reinstall.sh --platform=existing --projectDir=my-project

# The same thing by hand, two commands
./install.sh --uninstall --defaults --projectDir=my-project
./install.sh --defaults --platform=existing --projectDir=my-project
```

### What it does

1. Calls `uninstall.sh`, which backs up first and then deletes.
2. Calls `install.sh` with the same `--platform` and `--projectDir`.
3. If the uninstall fails, the reinstall stops before installing.

Flags are split between the two steps:

- `--keepDb`, `--keepFiles`, `--keepVhost`, `--keepHosts`, `--noBackup` and `--backupDir` go to `uninstall.sh` only.
- `--projectDir`, `--dbName`, `--dbUser`, `--dbPassword`, `--host` and `--defaults` go to both.
- Everything else (`--repoUrl`, `--branch`, `--webServer`, admin settings, ...) goes to the installer only.

**Keeping data:** `--keepDb` keeps the DB, and the installers reuse it (`CREATE DATABASE IF NOT EXISTS`). `--keepFiles` only makes sense with `--platform=existing`, which updates the existing checkout; the fresh Magento 2 / OpenMage installers stop when the project folder is still there (with `--defaults`) or ask to delete it.

```bash
./reinstall.sh --defaults --platform=existing --projectDir=my-project --keepDb
```

---

## Mode 8: Production

For a live store. Magento 2 (fresh or existing repo) only; OpenMage ignores `--production`.

```bash
# Fresh Magento 2, production, with HTTPS
./install.sh --defaults --platform=magento2 --projectDir=shop --host=shop.example.com \
  --dbPassword=... --adminEmail=you@example.com --adminPassword=... --production \
  --ssl=true --sslEmail=you@example.com

# Valkey instead of Redis, own Redis DBs (second store on the same server)
./install.sh --defaults --platform=magento2 --projectDir=shop2 --production \
  --cacheServer=valkey --redisCacheDb=3 --redisPageDb=4 --redisSessionDb=5

# Existing repo, production
./install.sh --defaults --platform=existing --projectDir=shop --repoUrl=... --production

# Already installed: add Redis + RabbitMQ, and optionally go production
./services.sh --projectDir=shop
./services.sh --defaults --projectDir=shop --production

# Already installed: HTTPS
./ssl.sh --projectDir=shop --host=shop.example.com --sslEmail=you@example.com
```

### What `--production` does

| Area | Setting |
|---|---|
| Cache + full-page cache | Redis (or Valkey) on `127.0.0.1:6379`, DB `0` and `1`. If the kit installs it: `maxmemory` RAM/4 (`--redisMaxMemory`), `allkeys-lru`, no disk snapshots |
| Sessions | Own Redis/Valkey instance on `127.0.0.1:6380` (`magentokit-redis-sessions` service), DB `2`: `noeviction`, snapshots to disk |
| Message queues | RabbitMQ on `localhost:5672`, own vhost and user (named after the project, random password, stored in `env.php`) |
| Magento mode | `deploy:mode:set production` (compiles code, deploys static content) |
| Indexers | `indexer:set-mode schedule`, then a full reindex |
| Cron | `cron:install --force` for `www-data` (only this project's block is replaced) |
| Admin | 2FA stays on, admin URL `admin_<random>` (or `--adminPath`), no sample data |
| PHP | `/etc/php/<ver>/{fpm,apache2,cli}/conf.d/90-magentokit.ini`: `memory_limit 2G`, OPcache 512 MB / 60000 files, `realpath_cache_size 10M`, `display_errors Off`, `expose_php Off` |
| Web server | Version hidden: Nginx `server_tokens off` (`conf.d/magentokit-hardening.conf`); Apache `ServerTokens Prod`, `ServerSignature Off`, `TraceEnable Off` (`conf-available/zz-magentokit-hardening.conf`) |
| `env.php` | Not readable by other users (`chmod o-rwx`) |
| `run.sh` | Maintenance mode on while it rebuilds |
| Last step | [`preprod-check.sh`](#mode-9-pre-production-check) |

Each part can be used without `--production` too, e.g. `--cacheServer=redis` on a development install.

### Redis or Valkey

- `redis`: `apt install redis-server` (every Ubuntu / Debian).
- `valkey`: `apt install valkey-server`, packaged in Debian 13+ and Ubuntu 24.10+. On older releases install Valkey yourself; a server already answering on `--redisHost:--redisPort` is used as-is, whichever it is.
- Magento talks to both the same way (`--cache-backend=redis`).
- **Two instances.** Cache and sessions need opposite rules when memory is full: cache entries may be thrown away, sessions (logins, carts) must not. So in production, with Redis on this machine, sessions get their own instance on port `6380`:
  - cache (`6379`, the distro's `redis-server` / `valkey-server`): `maxmemory` RAM/4 (256 MB–4 GB, or `--redisMaxMemory=2gb`), `maxmemory-policy allkeys-lru`, no snapshots. Set in a `# magentokit` block at the end of `/etc/redis/redis.conf` (`/etc/valkey/valkey.conf`), **only when the kit installed the server itself**; an existing server may be shared with other apps and is left alone (the check warns about its settings).
  - sessions (`6380`, systemd unit `magentokit-redis-sessions` / `magentokit-valkey-sessions`, config `/etc/redis/magentokit-sessions.conf`): `maxmemory` RAM/16 (128 MB–1 GB), `noeviction`, snapshots in `/var/lib/magentokit-<kind>-sessions`.
  - Other choices: `--redisSessionPort=6379` shares one instance (the default without `--production`), `--redisSessionHost` / `--redisSessionPort` point at your own.
  - `./services.sh` on a site whose sessions were on the cache instance moves them to `6380`: logged-in customers are logged out once.
- **Several projects on one server:** give each its own three DB numbers (they can share both instances). `cache:flush` empties the whole DB, so two projects sharing one flush each other's cache. The pre-production check warns about this.
- `--redisPassword` is used by Magento and set on the sessions instance; on the distro's instance add `requirepass` yourself.

### RabbitMQ

- Installed locally (`rabbitmq-server`) when `--amqpHost` is `localhost`. The project gets its own vhost and user with rights on that vhost only; `guest` is refused.
- A remote RabbitMQ (`--amqpHost=mq.internal`) is only checked: create the vhost and user there first.
- Re-running keeps the password that is already in `env.php`.
- Queue consumers are started by Magento's cron (`cron_consumers_runner`). For high volume run them under supervisor instead.

### HTTPS (Let's Encrypt)

`--ssl=true --sslEmail=EMAIL` on any installer (Magento 2, OpenMage, existing repo), or `./ssl.sh` for an installed project. Not tied to `--production`.

- **Needs:** `--host` is a public domain whose DNS points at this server, and port 80 is reachable from the internet. Checked before the install starts: `.local`, `.test`, IP addresses and placeholder emails such as `admin@your-domain.com` are refused.
- **How:** `certbot certonly --webroot` with the challenge served from `/var/www/letsencrypt` (every site the kit writes serves `/.well-known/acme-challenge/` over HTTP, before any redirect). Renewed by `certbot.timer`, which reloads the web server.
- **Site config:** whenever `/etc/letsencrypt/live/<host>/` has a certificate, the kit writes the site as HTTPS (TLS 1.2/1.3) with a 301 redirect from HTTP. This holds for the installers, `site.sh` and `restore.sh` alike, so regenerating a site keeps HTTPS.
- **Magento:** base URLs set to `https://<host>/`, HTTPS on the storefront and the admin (`setup:install` options, or `setup:store-config:set` for existing projects; OpenMage: `install.php --use_secure`).
- **Trying it out:** `--sslStaging` (installers) / `--staging` (`ssl.sh`) uses Let's Encrypt's test CA: no rate limits, but browsers don't trust the certificate. Delete it before the real one: `sudo certbot delete --cert-name <host>`.
- **Uninstall keeps the certificate** (so a restore on the same server keeps HTTPS, and reinstalls don't hit Let's Encrypt's limit of 5 duplicate certificates a week). `--removeCert` deletes it.
- Not set: HSTS. Turn it on in Magento (Stores > Configuration > General > Web > Base URLs (Secure) > Enable HTTP Strict Transport Security) once you are sure the store stays on HTTPS: browsers then refuse plain HTTP for that domain.

### Not done for you

- **Firewall** (allow 80, 443, SSH; keep MySQL, Redis 6379/6380, RabbitMQ 5672 and OpenSearch 9200 local), **backups, monitoring.**
- **Shared PHP settings:** the PHP settings file applies to every site on that PHP version.

---

## Mode 9: Pre-production Check

```bash
./preprod-check.sh --projectDir=shop            # PASS / WARN / FAIL per check
./preprod-check.sh --projectDir=shop --strict   # warnings count as failures too (CI / deploy gate)
./install.sh --preprod --projectDir=shop
```

Read-only: it changes nothing. Exit code `0` = no FAIL (and no WARN with `--strict`), `1` = something to fix, `2` = can't check (not a Magento 2 project). The production installs run it at the end.

| Area | Checks |
|---|---|
| Magento | Production mode, DB up to date (`setup:db:status`), maintenance mode off, all caches on, indexers on schedule and none needing a reindex, 2FA on, no sample data modules, admin URL not `/admin`, HTTPS base URLs, search engine reachable |
| `env.php` | `MAGE_MODE`, cache / full-page cache / sessions on Redis and each answering, sessions on their own instance, Redis DBs not shared with other projects in `/var/www/html`, cache server `maxmemory` + `allkeys-*` policy, session server `noeviction`, Redis version, RabbitMQ reachable and its login working, `env.php` not world-readable |
| Cron | Cron daemon running, Magento cron in `www-data`'s crontab, last successful job less than 15 minutes ago |
| PHP | CLI and web PHP 8.2 / 8.3; for the web PHP (FPM or Apache module, its own `php.ini`): `memory_limit`, `display_errors`, Xdebug, OPcache size, `expose_php`, `realpath_cache_size`, required extensions |
| Services | MySQL, OpenSearch, web server, PHP-FPM, Redis/Valkey (and the sessions instance), RabbitMQ running and enabled at boot |
| Web server | Site enabled, config test passes, version hidden, base URLs answer (through 127.0.0.1, so before DNS is switched; HTTPS checks the certificate), Let's Encrypt certificate expiry and `certbot.timer`, static content deployed |
| Files | No world-writable files, everything owned by `www-data`, no `auth.json` in the project, no unexpected PHP files in `pub/`, disk usage |

---

## After Install

```text
Store:  http://test.magento.com.local/
Admin:  http://test.magento.com.local/admin
User:   admin / admin123 (the defaults)
```

```bash
# Rebuild after a code change
cd /var/www/html/test && ./run.sh

# Update an existing repo
cd /var/www/html/my-project && git pull && composer install && ./run.sh
```

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `composer create-project` 403 | Check that `auth.json` next to the scripts (and `/var/www/.config/composer/auth.json`) has valid repo.magento.com keys. OpenMage needs no keys. For a private Git repo, check that `git clone` works by hand (SSH key or token). |
| `OpenSearch not running` | `sudo systemctl start opensearch` and check port 9200, or pass `--searchHost` / `--searchPort`. Magento 2 only. |
| `DB access denied` | Check `--dbUser` / `--dbPassword` and the MySQL `root` password. Try `sudo mysql -u root -p` by hand. |
| `Branch main not found` | The script falls back to `master`, or pass `--branch=your-branch`. `git ls-remote --heads <repoUrl>` lists the branches. |
| `env.php not found` | Pass `--envFile=path/to/env.php`, or `--envFile=skip` to use the repo's own `env.php`. Check that `bk/env.php` exists next to the scripts. |
| Permission denied / root-owned files | Don't run the scripts with `sudo ./install.sh`; run them as a normal user. To fix existing files: `sudo chown -R www-data:www-data /var/www/html/<project>`. |
| Port 80 already in use | Apache and Nginx both running? Keep one: `sudo systemctl disable --now nginx` (or `apache2`). Apache: `sudo apache2ctl -S`. Nginx: `sudo nginx -T \| grep server_name`. |
| `/var/www/html/<project> already exists` | The fresh installers won't delete a project without a backup in `--defaults` mode. Use `--reinstall`, or `uninstall.sh` first. |
| Uninstall didn't drop the DB | You passed `--keepDb`, or the DB credentials are wrong. Check the backup's `RESTORE.txt` and `sudo mysql -u root -p -e "SHOW DATABASES;"`. |
| Site not working / 404 | Apache: check the document root (Magento 2 = `<project>/pub`, OpenMage = `<project>`) and `sudo apache2ctl -S`. Nginx: `sudo nginx -t`, check `/etc/nginx/sites-enabled/<project>.conf` exists and `php<ver>-fpm` is running (`systemctl status php8.3-fpm`). Check `/etc/hosts` has `127.0.0.1 <host>`. |
| 502 Bad Gateway (Nginx) | PHP-FPM isn't reachable: start `php<ver>-fpm` for the site's version, or rewrite the site with `./site.sh --projectDir=<project>`. |
| Static content missing / blank page | `cd /var/www/html/<project> && ./run.sh` (`setup:upgrade`, `di:compile`, `static-content:deploy`, cache flush). |
| Git shows every file modified | `git config core.fileMode false` in the project. Existing-repo mode does this automatically. |
| Composer slow / out of memory | The scripts already use `php -d xdebug.mode=off`. Raise `memory_limit` to `2G` or `-1` in `php.ini`. |
| `valkey-server is not in this machine's apt sources` | Valkey isn't packaged for this release: use `--cacheServer=redis`, or install Valkey yourself (it is used if it answers on the port). |
| `setup:upgrade` fails with an AMQP / connection error | RabbitMQ in `env.php` isn't reachable or the login fails: `./preprod-check.sh --projectDir=<project>` shows which; `./services.sh --projectDir=<project>` fixes a local one. |
| Store stuck in maintenance mode | A production `./run.sh` or `services.sh --production` step failed. Fix the error, re-run, or `sudo -u www-data php bin/magento maintenance:disable`. |
| `certbot could not get a certificate` | DNS for the host must point at this server and port 80 must be open from the internet. Test with `--sslStaging` first (no rate limits). Log: `/var/log/letsencrypt/letsencrypt.log`. |
| Restored store redirects to the old domain | Base URLs are only corrected when the rebuild runs (not with `--skipBuild`): `bin/magento setup:store-config:set --base-url=http://<host>/ --base-url-secure=http://<host>/` |
| Sessions / carts lost between two shops | Both use the same Redis DBs. Give each its own `--redisCacheDb` / `--redisPageDb` / `--redisSessionDb` (`./services.sh` can change them). |

---

## Testing

```bash
tests/test-arg-safety.sh
```

Checks that `--key=value` overrides, prompt answers and defaults are stored as literal text and never run
as shell code (for example a password containing `$(...)`, backticks or quotes), and that the helpers reject
anything other than a plain variable name. It loads only the `get_val` / `get_yn` helpers, needs no root and
changes nothing on the machine. CI runs it, plus `bash -n` on every script, on each push.

## File Structure

```text
magentokit/
  install.sh
  install-magento2.sh
  install-openmage.sh
  install-existing.sh
  uninstall.sh
  restore.sh
  reinstall.sh
  site.sh
  services.sh
  ssl.sh
  preprod-check.sh
  ui.sh
  install-web.sh
  web-ui.py
  common.sh
  README.md
  auth.json            <- your repo.magento.com keys (not committed)
  bk/env.php           <- optional env.php for existing-repo mode (not committed)

/var/www/html/
  test/                <- Magento 2 fresh install
  openmage/            <- OpenMage fresh install
  my-project/          <- existing repo clone

~/magento-backups/
  my-project-20261214-101500/
    files.tar.gz  files.zip  db.sql.gz  db.zip  vhost.conf  env.php  crontab.txt  RESTORE.txt
```

---

## Scripts

The scripts themselves are the reference: run any of them with `--help`. Shared helpers (name checks, `/etc/hosts` editing, MySQL login, PHP switching, Apache / Nginx site config, Redis / RabbitMQ setup, production steps) live in `common.sh`, which every script sources, so keep all the files together in one folder.
