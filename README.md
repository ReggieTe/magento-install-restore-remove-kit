# Magento Installer — All Modes

One set of scripts to install, uninstall, and reinstall Magento 2, OpenMage, or an existing Git repo.

- **Fresh Magento 2** — `install-magento2.sh` — Magento 2.4.7-p3 from repo.magento.com, PHP 8.3, OpenSearch
- **Fresh OpenMage** — `install-openmage.sh` — OpenMage LTS (Magento 1 fork), PHP 8.1+ (keeps the installed PHP), no OpenSearch
- **Existing Repo** — `install-existing.sh` — Clone Git repo, `composer install`, `setup:upgrade`, no fresh DB wipe
- **Uninstall** — `uninstall.sh` — Auto-backup first, then deletes vhost + hosts + DB + files
- **Launcher** — `install.sh` — Asks which mode, then calls the right script. No install/uninstall logic inside.
- **Reinstall** — `reinstall.sh` — Calls `uninstall.sh` then `install.sh`
- **Restore** — `restore.sh` — Restores a backup on the same or another machine (backs up whatever it replaces first)
- **Site config** — `site.sh` — Rewrites one project's Apache/Nginx site, e.g. to give it its own PHP version (Nginx)

All scripts support `--defaults` (non-interactive, use defaults, auto-confirm) and `--help`. Apache or Nginx: `--webServer=apache|nginx|auto`.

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

> **Security note:** Never commit `auth.json` or `bk/env.php` to Git. They contain private keys and DB passwords. Keep them in `.gitignore`.

---

## Table of Contents

1. [Quick Start](#quick-start) · [Web UI and Terminal UI](#web-ui-and-terminal-ui)
2. [Files](#files)
3. [Common Flags](#common-flags) · [Web Server: Apache or Nginx](#web-server-apache-or-nginx)
4. [Mode 1: Fresh Magento 2 — Detailed](#mode-1-fresh-magento-2--detailed)
5. [Mode 2: Fresh OpenMage — Detailed](#mode-2-fresh-openmage--detailed)
6. [Mode 3: Existing Repo — Detailed](#mode-3-existing-repo--detailed)
7. [Mode 4: Both Fresh — Detailed](#mode-4-both-fresh--detailed)
8. [Mode 5: Uninstall — Detailed](#mode-5-uninstall--detailed)
9. [Mode 6: Reinstall — Detailed](#mode-6-reinstall--detailed)
10. [After Install](#after-install)
11. [Troubleshooting](#troubleshooting)
12. [File Structure](#file-structure)
13. [Scripts](#scripts)

---

## Quick Start

```bash
chmod +x install.sh install-*.sh uninstall.sh reinstall.sh

# Interactive — asks everything
./install.sh

# Help — for any script
./install.sh --help
./uninstall.sh --help
./install-existing.sh --help
./install-magento2.sh --help
./install-openmage.sh --help
./reinstall.sh --help
```

*Prerequisites for Magento 2 fresh install:*
- Magento Marketplace keys in `auth.json` next to the scripts (the installer copies it to `/var/www/.config/composer/auth.json`, the Composer home used by `www-data`, before `create-project`; it stops early if no keys are found):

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

- OpenSearch running on port 9200 (Magento 2 only, not needed for OpenMage or Existing Repo if already installed)
- Ubuntu / Debian with `sudo` access
- PHP will be auto-installed if missing: PHP 8.3 for Magento 2 (8.2 is also accepted), OpenMage keeps any installed PHP 8.1+ and otherwise installs 8.3

---

## Files
File | What it does | PHP | Search | DocumentRoot | Install Command
`install.sh` | Launcher only, routes to others | — | — | — | —
`install-magento2.sh` | Fresh Magento 2.4.7-p3 | 8.2 / 8.3 | OpenSearch required | `.../pub` | `bin/magento setup:install`
`install-openmage.sh` | Fresh OpenMage LTS | 8.1+ (keeps installed) | None (MySQL search) | `.../` | `install.php`
`install-existing.sh` | Clone existing Git repo | installed PHP (8.3 if none) | Depends on repo | `.../pub` for M2 | `composer install` + `./run.sh`
`uninstall.sh` | Backup + delete | — | — | — | —
`reinstall.sh` | Uninstall + Install | — | — | — | Calls `uninstall.sh` + `install.sh`
`restore.sh` | Restore a backup (same or another machine) | — | — | — | —
`ui.sh` | Terminal menu (whiptail/dialog) | — | — | — | Calls the scripts above
`install-web.sh` + `web-ui.py` | Browser UI on `127.0.0.1:8000` (token required) | — | — | — | Calls the scripts above
`site.sh` | Rewrite one project's site config / per-site PHP (Nginx) | chosen per site | — | — | —
`common.sh` | Shared helpers, sourced by the scripts | — | — | — | —
---

## Common Flags

These flags work on all install scripts. Uninstall has its own flags, see Mode 5.
Flag | Example | Description
`--defaults` | `--defaults` | Non-interactive, use all defaults, auto-confirm, no prompts
`--projectDir=NAME` | `--projectDir=myshop` | Project folder name, also default DB name and host prefix
`--host=HOST` | `--host=myshop.local` | Host to use. Default: `<project>.magento.com.local`
`--dbHost=HOST` | `--dbHost=localhost` | DB host
`--dbName=NAME` | `--dbName=myshop` | DB name. Default: `= projectDir`
`--dbUser=USER` | `--dbUser=root` | DB user
`--dbPassword=PASS` | `--dbPassword=Secret123` | DB password
`--adminFirstname=NAME` | `--adminFirstname=Admin` | Admin firstname
`--adminLastname=NAME` | `--adminLastname=User` | Admin lastname
`--adminEmail=EMAIL` | `--adminEmail=admin@example.com` | Admin email
`--adminUser=USER` | `--adminUser=admin` | Admin username
`--adminPassword=PASS` | `--adminPassword=admin123` | Admin password
`--language=CODE` | `--language=en_US` | Language
`--currency=CODE` | `--currency=USD` | Currency
`--timezone=TZ` | `--timezone=America/Chicago` | Timezone
`--useRewrites=1/0` | `--useRewrites=1` | Use rewrites (Magento 2 only)
`--local=true/false` | `--local=false` | Local mode, disables 2FA (Magento 2 only)
`--sampledata=true/false` | `--sampledata=false` | Install sample data
`--repoUrl=URL` | `--repoUrl=https://github.com/your-org/your-repo.git` | Existing repo only
`--branch=BRANCH` | `--branch=main` | Existing repo only
`--envFile=PATH` | `--envFile=bk/env.php` | Existing repo only, path to http://env.php to copy, or `skip`
`--skipComposer` | `--skipComposer` | Existing repo only, skip composer install
`--skipDbCreate` | `--skipDbCreate` | Existing repo only, skip DB create
`--skipVhost` | `--skipVhost` | Existing repo only, skip vhost/hosts
`--platform=NAME` | `--platform=magento2` | Launcher only: `magento2` / `openmage` / `existing` / `both`
*Priority:* CLI flag `--projectDir=X` > interactive answer > default. In `--defaults` mode, CLI flag wins, otherwise default is used, no prompt.

---

## Web Server: Apache or Nginx

Every installer, `restore.sh` and both UIs take `--webServer=apache|nginx|auto` (default `auto`).

- `auto` uses the server that is running, else the one installed, else **Apache**. On a bare machine, `restore.sh` uses whichever server the backup's site config was written for.
- The installers stop early if the *other* server is running (both want port 80): use its flag, or stop it first (`sudo systemctl disable --now apache2` / `nginx`).

 | Apache | Nginx
PHP | `libapache2-mod-php<ver>` | `php<ver>-fpm` (socket `/run/php/php<ver>-fpm.sock`)
Site file | `/etc/apache2/sites-available/<project>.conf` + `a2ensite` | `/etc/nginx/sites-available/<project>.conf` + link in `sites-enabled/`
Magento 2 | `DocumentRoot <project>/pub`, `.htaccess` rules | `set $MAGE_ROOT <project>;` + Magento's own `nginx.conf.sample` (from the project or `vendor/magento/magento2-base`), copied to `/etc/nginx/magentokit/<project>.nginx.conf.sample` with PHP pointed at the site's own upstream `fastcgi_backend_<project>` (defined in the site file)
OpenMage | `DocumentRoot <project>` | `root <project>;` with the usual Magento 1 rules: `/app`, `/lib`, `/var`, `/shell`, dot-files etc. denied, everything else routed to `index.php`
Logs | `/var/log/apache2/` | `/var/log/nginx/<project>.access.log` / `.error.log`

Every site change is checked (`apache2ctl configtest` / `nginx -t`) before reloading; if the check fails, the new site is disabled again so the server keeps running. 

**PHP per site (Nginx):** each site talks to its own PHP-FPM socket (`/run/php/php<ver>-fpm.sock`), so sites on one machine can run different PHP versions. A site starts on the CLI PHP that was current when it was installed or restored. To change one site:

```bash
./site.sh --projectDir=shop-a --php=8.2     # installs php8.2-fpm + extensions if needed, rewrites only this site
./site.sh --projectDir=shop-a               # rewrite with the current PHP, e.g. after a Magento upgrade
```

`bin/magento` and cron still use the CLI PHP: for a site on another version, run `php8.2 bin/magento ...`. With Apache (mod_php) there is one PHP version for all sites, and `site.sh` refuses a different `--php`. Sites created by an earlier version of the kit use the shared `/etc/nginx/conf.d/magentokit-fastcgi.conf` upstream; running `site.sh` once on them switches them to their own.

---

## Mode 1: Fresh Magento 2 — Detailed

### When to use
You want a brand new Magento 2 store from scratch. No existing code. You want modern API, GraphQL, PWA, MSI, long-term support.

### Defaults
Setting | Default
Project Dir / DB Name | `test`
Host | `<project>.magento.com.local`
URL | `http://<host>/`
DB Host / User / Password | `localhost` / `root` / `Magento_2`
Admin | `admin` / `admin123` / `admin@your-domain.com` / `Admin User`
Language / Currency / Timezone | `en_US` / `USD` / `America/Chicago`
Use Rewrites | `1`
Local mode (disables 2FA) | `yes` (`true`)
Sample data | `yes` (`true`)
Start OpenSearch | `yes` (`true`)
PHP Version | `8.3`
### Usage
# Interactive — choose 1 in launcher
./install.sh

# Non-interactive — all defaults
./install.sh --defaults --platform=magento2

# Non-interactive + override
./install.sh --defaults --platform=magento2 \
  --projectDir=myshop \
  --dbPassword=MySecret123 \
  --adminUser=admin \
  --adminPassword=admin123

# Direct, bypass launcher
./install-magento2.sh --defaults --projectDir=myshop
./install-magento2.sh --projectDir=myshop --dbPassword=Secret123
### What it does — Step by step

1. *Pre-flight checks — install if missing, skip if present:*
   - Checks `sudo` exists, else aborts
   - Runs `apt-get update`
   - *PHP version:* If `php` exists, checks version. If not `8.3`, installs PHP 8.3 via `ppa:ondrej/php`, sets `update-alternatives`, disables old `php*` Apache module, enables `php8.3`. If `php` missing, installs PHP 8.3 + `libapache2-mod-php8.3`.
   - *PHP extensions:* Checks each via `php -m`, installs only missing via `apt`. Extensions checked: `bcmath`, `ctype`, `curl`, `dom`, `gd`, `hash`, `iconv`, `intl`, `mbstring`, `openssl`, `pdo_mysql`, `simplexml`, `soap`, `sodium`, `xsl`, `zip`. Mapping: e.g. `bcmath` -> `php8.3-bcmath`, `dom`/`simplexml` -> `php8.3-xml`, `pdo_mysql` -> `php8.3-mysql`, etc. If already installed, prints `[SKIP]`, else `[INSTALL]`.
   - *Composer:* If `composer` exists, prints version and skips. Else installs via `getcomposer.org/installer` to `/usr/local/bin/composer`.
   - *Apache2:* If `apache2` exists, skips. Else `apt install apache2`. Then `systemctl enable` + `start`.
   - *MySQL:* If `mysql` exists, skips. Else `apt install mysql-server`. Then `enable` + `start`.
   - *OpenSearch (checked first, before anything is installed):* if `<searchHost>:<searchPort>` (default `localhost:9200`, flags `--searchHost` / `--searchPort`) answers, OK. Else if the `opensearch` service exists and `startOpenSearch=true`, it is started later. Otherwise the script stops — it does not auto-install OpenSearch (install varies by OS).
   - *Other tools:* `git`, `unzip` — checks each, installs if missing.
   - Prints `[INFO] php.ini: <path>` for reference.
2. *Confirm:* In interactive mode, prints all settings and asks `Proceed? (y/n) [y]`. In `--defaults`, auto-proceeds.
3. *Hosts:* If the exact host name is not already in `/etc/hosts` (whole-name match, so `test` is not confused with `mytest`), backs up `/etc/hosts` to `/etc/hosts.magentokit-<timestamp>.bak` and appends `127.0.0.1 <host>`. Else skips.
4. *Site config* (Apache shown; for Nginx see [Web Server](#web-server-apache-or-nginx) — written after `create-project`, because it includes the project's `nginx.conf.sample`): Writes `/etc/apache2/sites-available/<project>.conf` via `tee` (not `sudo echo >` which fails because `>` runs as user, not root). Content:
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
Then `a2ensite <project>.conf`, `a2enmod rewrite`, `systemctl reload apache2`.
5. *Database:* ``mysql -u <dbUser> -p<dbPassword> -e "CREATE DATABASE IF NOT EXISTS `<dbName>`"`` (backticked, so names like `my-project` work). Does not drop existing DB.
6. *Create project:* If `/var/www/html/<project>` exists, interactive mode asks before deleting it (no backup); `--defaults` stops with an error instead — use `--reinstall` or `uninstall.sh` to back it up first. This check happens before anything is installed or changed. Then `sudo -u www-data env COMPOSER_HOME=/var/www/.config/composer php -d xdebug.mode=off $(command -v composer) create-project --repository-url=https://repo.magento.com/ magento/project-community-edition=2.4.7-p3 <webRoot>`. Runs as `www-data` so files are not root-owned.
7. *Permissions:* `chown -R www-data:www-data`, `find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w`, `-type d -exec chmod g+ws`, `chmod u+x bin/magento`. Does NOT use `chmod 777 -R`.
8. *auth.json:* `SCRIPT_DIR/auth.json` is installed into www-data's Composer home before `create-project`, and also copied into the project root (mode 600) because `sampledata:deploy` reads it there.
9. *Magento install:* If OpenSearch isn't answering yet, starts it and waits up to 60 s (stops with an error if it never comes up). Then `sudo -u www-data php bin/magento setup:install --base-url=... --db-host=... --db-name=... --db-user=... --db-password=... --admin-firstname=... --admin-lastname=... --admin-email=... --admin-user=... --admin-password=... --language=... --currency=... --timezone=... --search-engine=opensearch --opensearch-host=... --opensearch-port=... --use-rewrites=...` (every value quoted, so names/passwords with spaces work)
10. *Local dev:* If `local=true`, disables `Magento_AdminAdobeImsTwoFactorAuth` + `Magento_TwoFactorAuth`.
11. *Sample data:* If `sampledata=true`, runs `sampledata:deploy` + `setup:upgrade`.
12. *Create http://run.sh:* Writes `run.sh` in project root with:
    #!/bin/bash
    sudo -u www-data php bin/magento setup:upgrade
    sudo -u www-data php bin/magento setup:di:compile
    sudo -u www-data php bin/magento setup:static-content:deploy -f en_US en_GB
    sudo -u www-data php bin/magento cache:clean
    sudo -u www-data php bin/magento cache:flush
    sudo chmod -R g+w var/ pub/ generated/
Then `chmod +x run.sh`, `chown www-data:www-data run.sh`.
13. *Final build:* `deploy:mode:set developer`, `setup:upgrade`, `setup:di:compile`, `setup:static-content:deploy -f en_US en_GB`, `cache:clean`, `cache:flush`, fix permissions again.
14. *Done:* Prints Store URL, Admin URL + credentials, and `cd <webRoot> && ./run.sh` for rebuilds.

### After install
# Store
http://test.magento.com.local/
# Admin
http://test.magento.com.local/admin
# User: admin / Pass: admin123
# Rebuild
cd /var/www/html/test && ./run.sh
---

## Mode 2: Fresh OpenMage — Detailed

### When to use
You want lighter, faster, cheaper hosting. You have Magento 1 extensions. You don't want OpenSearch / Elasticsearch. You don't need Magento 2 GraphQL / PWA.

### Differences from Magento 2
 | Magento 2.4.7-p3 | OpenMage LTS
Base | Magento 2 | Fork of Magento 1.9
PHP | 8.2 / 8.3 | 8.1+ (the installer keeps whatever 8.1+ is installed)
Search | OpenSearch required | None — MySQL search
Install command | `bin/magento setup:install` | Web installer or `install.php` CLI
Composer package | `magento/project-community-edition` | `openmage/magento-lts`
Sample data | `sampledata:deploy` | Separate sample data installer
Admin 2FA | Yes | No
`bin/magento` commands | Yes | No — Admin / `mage` shell
DocumentRoot | `.../pub` | `.../` (project root)
You cannot just swap the repo URL in the Magento 2 script. The install commands, PHP version, vhost, and search requirements are all different.

### Defaults
Setting | Default
Project Dir | `openmage` (or `test` if using launcher defaults)
Host | `<project>.magento.com.local`
DB | `= projectDir`
Admin | `admin` / `admin123`
Language / Currency / Timezone | `en_US` / `USD` / `America/Chicago`
Sample data | `yes`
PHP Version | installed PHP if 8.1+, else installs `8.3`
### Usage
# Interactive — choose 2
./install.sh

# Non-interactive
./install.sh --defaults --platform=openmage

# Override
./install.sh --defaults --platform=openmage \
  --projectDir=openmage \
  --dbPassword=MySecret123

# Direct
./install-openmage.sh --defaults --projectDir=openmage
### What it does — Step by step

1. *Pre-flight:* Same pattern as Magento 2, but any installed PHP 8.1+ is kept (so a Magento 2 site on the same machine keeps its 8.2/8.3). Extensions checked: `bcmath`, `curl`, `gd`, `intl`, `mbstring`, `pdo_mysql`, `soap`, `xsl`, `zip`, `openssl`, `hash`, `dom`, `simplexml`. No OpenSearch check — prints `[INFO] OpenMage does NOT need OpenSearch - skipping`.
2. *Hosts + Vhost:* Same as Magento 2, but `DocumentRoot` is `/var/www/html/<project>` (not `/pub`). This is critical — OpenMage `index.php` is in root, not in `pub`.
3. *DB:* `CREATE DATABASE IF NOT EXISTS`.
4. *Create project:* `sudo -u www-data composer create-project openmage/magento-lts <webRoot> --no-dev`. This is the swap — `openmage/magento-lts`, not `magento/project-community-edition`.
5. *Permissions:* `chown -R www-data:www-data`, `chmod -R g+w var/ media/ app/etc/`.
6. *Install:* Via CLI installer, not `bin/magento`:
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
7. *Sample data:* If enabled, tries `php -f shell/openmage-sample-data.php -- install`, else warns to install manually from Admin > System > Import.
8. *Done:* Prints Store + Admin URLs.

---

## Mode 3: Existing Repo — Detailed

### When to use
You already have a Git repo with Magento code. You don't want a fresh install. You want to clone, install dependencies, copy config, and build. Second run should update, not wipe.

### Defaults
Setting | Default
Project Dir | `my-project`
Repo URL | `https://github.com/your-org/your-repo.git`
Branch | `main` (falls back to `master` if `main` missing)
Host | `<project>.magento.com.local`
DB Host / User / Password | `localhost` / `root` / `Magento_2`
DB Name | `= projectDir`
Env file | `bk/env.php` (relative to script dir, `skip` / `none` to skip)
Skip Composer | `no`
Skip DB Create | `no`
Skip Vhost | `no`
PHP Version | `8.3` (auto-detect, see below)
### Usage
# Interactive — choose 3
./install.sh

# Non-interactive
./install.sh --defaults --platform=existing \
  --projectDir=my-project \
  --repoUrl=https://github.com/your-org/your-repo.git \
  --branch=main \
  --envFile=bk/env.php

# Direct
./install-existing.sh --defaults --projectDir=my-project

# Second run — will NOT delete, will git pull + composer install + ./run.sh
./install-existing.sh --defaults --projectDir=my-project

# Skip parts
./install-existing.sh --defaults --projectDir=my-project --skipComposer
./install-existing.sh --defaults --projectDir=my-project --envFile=skip
### What it does — Step by step

1. *Pre-flight:* Same checks as Magento 2: PHP 8.3 + extensions, Composer, Apache2, MySQL, Git, Unzip. Does not require OpenSearch install, but will start it if present.
2. *Hosts + Vhost:* Same as Magento 2: `DocumentRoot = <webRoot>/pub`, `ServerName = <host>`. Skipped if `--skipVhost`.
3. *DB:* `CREATE DATABASE IF NOT EXISTS <dbName>`. Does *NOT* drop existing DB, does *NOT* wipe data. Skipped if `--skipDbCreate`.
4. *Clone or Pull — the core edge case:*
   - *Branch:* checks the exact branch with `git ls-remote --exit-code --heads <repoUrl> refs/heads/<branch>`; if it doesn't exist, warns and uses `master`, then `main`; if none can be read, stops (wrong URL or no access).
   - *If `<webRoot>/.git` exists:* Project already cloned. Fetches `origin/<branch>`, checks it out and fast-forwards (`git merge --ff-only`). If the local branch has diverged it stops and asks you to resolve it. Does NOT delete.
   - *If `<webRoot>` exists but no `.git`:* Folder exists but not a Git repo. In interactive, asks `Delete it? (y/n) [n]`. In `--defaults`, auto-deletes. Then clones.
   - *If `<webRoot>` missing:* Clones: `git clone --branch <branch> <repoUrl> <webRoot>`. If that fails (branch missing), falls back to `git clone <repoUrl> <webRoot>` (default branch).
   - Network access (clone/fetch) runs as **you**, so your SSH keys / credential helper work for private repos. The checkout is then owned by `www-data`. For updates, `www-data` fetches directly when it can (public repos); otherwise the script fetches as you into a temporary bare copy and `www-data` fetches from that.
   - After clone/pull, runs `git config core.fileMode false` scoped to project, so permission changes don't show as modified files in Git. This fixes the old script's `chmod 777` + Git noise problem.
5. *Copy http://run.sh:*
   - Looks in script dir first: if `SCRIPT_DIR/run.sh` exists, copies it to `<webRoot>/run.sh`.
   - Else if `./run.sh` already in project, keeps it.
   - Else creates default `run.sh` with `setup:upgrade` + `di:compile` + `static-content:deploy` + `cache:clean/flush`.
   - Then `chmod +x run.sh`, `chown www-data:www-data run.sh`.
   - Old bug fixed: old script did `sudo cp run.sh <project>/run.sh` assuming `run.sh` was in current folder, failed if not there. New script checks multiple locations and creates default if missing.
6. *Copy http://env.php:*
   - If `--envFile` is `skip` / `none` / empty, skips.
   - Else if `SCRIPT_DIR/<envFile>` exists (e.g. `bk/env.php` next to script), copies it to `app/etc/env.php` (creates `app/etc` if needed).
   - Else if `<envFile>` exists relative to current dir, copies it.
   - Else if `app/etc/env.php` already exists in repo, keeps it and prints `[SKIP]`.
   - Else warns: `env.php not found` and project will need manual `env.php` or `setup:install`.
   - Old bug fixed: old script did `sudo cp bk/env.php ...` assuming `bk/` exists, failed if not there.
7. *auth.json:* If `SCRIPT_DIR/auth.json` exists, it is installed into www-data's Composer home (`/var/www/.config/composer`), NOT into the git checkout, so it can't be committed by accident.
8. *Permissions:* `chown -R www-data:www-data`, `find var generated vendor pub/static pub/media app/etc -type f -exec chmod g+w`, `-type d -exec chmod g+ws`, `chmod u+x bin/magento`. Does NOT use `chmod 777 -R`. Old script used `chmod 777 -R`, which is a security hole and makes Git show every file as modified.
9. *Composer install:* If `--skipComposer` is false, runs `composer install --no-interaction --optimize-autoloader` as `www-data` (with `COMPOSER_HOME=/var/www/.config/composer`). Runs as `www-data`, with `xdebug.mode=off` for performance. Old script ran `composer install` as root, creating root-owned files.
10. *Build:* Runs `./run.sh` as the current user (run.sh itself calls `sudo -u www-data` for each command): `setup:upgrade` + `di:compile` + `static-content:deploy` + `cache:clean/flush`. Then `deploy:mode:set developer` (best-effort), `cache:clean`, `cache:flush`.
11. *Done:* Prints Store, Admin, `cd <webRoot> && ./run.sh` for rebuild, and `cd <webRoot> && git pull && composer install && ./run.sh` for updates.

### Update workflow for existing repo
cd /var/www/html/my-project
git pull
composer install
./run.sh
# Or just re-run the installer — it does all three:
./install-existing.sh --defaults --projectDir=my-project
---

## Mode 4: Both Fresh — Detailed

Installs Magento 2 + OpenMage one after the other, as two separate projects.
./install.sh --defaults --platform=both
./install.sh --defaults --platform=both --m2Project=shop-m2 --omProject=shop-om
# Result: http://magento2.magento.com.local and http://openmage.magento.com.local (default names)
*What it does:* Calls `install-magento2.sh --projectDir=<m2Project>` (default `magento2`), then `install-openmage.sh --projectDir=<omProject>` (default `openmage`). `--projectDir`, `--host` and `--dbName` are refused with `both` (they would make the two installs share a folder and DB), and the two names must differ. Interactive mode asks for both names.

---

## Mode 5: Uninstall — Detailed

### When to use
You want to remove a project completely: files + vhost + hosts entry + DB. But you want a backup first, so you can restore if you made a mistake.

### Backup is ON by default

Previous versions required `--backup` flag. New version: backup happens automatically. Use `--noBackup` to skip (dangerous, asks for `YES` confirmation in interactive).

### Usage
# Via launcher
./install.sh --uninstall --projectDir=my-project
./install.sh --uninstall --defaults --projectDir=my-project

# Direct
./uninstall.sh --projectDir=my-project
./uninstall.sh --defaults --projectDir=my-project
./uninstall.sh --help
### What it does — Step by step, in order

1. *Parse args + Confirm:*
   - `projectDir` is REQUIRED. If missing in interactive, asks `Project directory to uninstall [my-project]`. If missing in `--defaults`, aborts with error.
   - `host` defaults to `<project>.magento.com.local` unless `--host` given.
   - `dbName` defaults to `= projectDir` unless `--dbName` given.
   - `dbUser` defaults to `root`, `dbPassword` defaults to `Magento_2`.
   - Flags: `--keepDb`, `--keepFiles`, `--keepVhost`, `--keepHosts`, `--backupDir`, `--noBackup`.
   - `doBackup` defaults to `true`. Only `--noBackup` / `--skipBackup` / `--backup=false` turns it off.
   - Prints summary: Project Dir, Vhost, Hosts entry, DB, Backup path, Platform.
   - In interactive: asks `Type '<project>' to confirm` — typing `y` is not enough, must type exact project name. If mismatch, aborts.
   - In `--defaults`: auto-confirms, prints `[AUTO] Proceeding without confirmation`.
2. *Backup FIRST — always, before any delete:*
   - Creates `backupPath = <backupDir>/<project>-YYYYMMDD-HHMMSS`, e.g. `~/magento-backups/my-project-20261214-101500/`. `backupDir` defaults to `~/magento-backups` (not `/tmp`, which is wiped on reboot), override with `--backupDir=/home/user/backups`. The folder belongs to the user running the script and is mode 700.
   - If `files.tar.gz` or `db.sql.gz` can't be created (or the dump has no `Dump completed` marker), the script stops and **deletes nothing**. A failed `.zip` copy is only a warning.
   - *2a. Files:* If `<webRoot>` exists and `keepFiles=false`, runs:
     sudo tar -czf <backupPath>/files.tar.gz \
       --exclude="<project>/var/cache" \
       --exclude="<project>/var/page_cache" \
       --exclude="<project>/var/session" \
       --exclude="<project>/generated" \
       --exclude="<project>/pub/static" \
       -C /var/www/html <project>
Excludes cache, page_cache, session, generated, pub/static — they are rebuildable via `./run.sh` and can be GBs. Includes code + media + `app/etc/env.php`. Prints size via `du -h`.
     If `keepFiles=true`, skips files backup — keeping files, no need to backup.
     If `<webRoot>` missing, skips with warning.
   - *2b. DB:* If `keepDb=false`, runs:
     sudo mysqldump -u <dbUser> -p<dbPassword> <dbName> | gzip > <backupPath>/db.sql.gz
Prints size. If fails (DB missing or wrong password), warns but continues.
     If `keepDb=true`, skips DB backup — keeping DB.
   - *2c. Config:* Copies vhost file if exists to `<backupPath>/vhost.conf`. Copies `<webRoot>/app/etc/env.php` if exists to `<backupPath>/env.php`.
   - *2d. http://RESTORE.txt:* Writes `<backupPath>/RESTORE.txt` with:
     Backup created: <timestamp>
     Project: <project>
     Host: <host>
     DB: <dbName>
     Files: files.tar.gz
     DB dump: db.sql.gz
     Vhost: vhost.conf
     Env: env.php

     TO RESTORE:
       sudo tar -xzf <backupPath>/files.tar.gz -C /var/www/html/
       sudo mysql -u <dbUser> -p -e "CREATE DATABASE IF NOT EXISTS <dbName>;"
       zcat <backupPath>/db.sql.gz | sudo mysql -u <dbUser> -p <dbName>
       sudo cp <backupPath>/vhost.conf /etc/apache2/sites-available/<project>.conf
       sudo a2ensite <project>.conf
       sudo systemctl reload apache2
       echo "127.0.0.1       <host>" | sudo tee -a /etc/hosts
       sudo cp <backupPath>/env.php /var/www/html/<project>/app/etc/env.php
- Prints `[OK] Backup complete: <backupPath>`.
   - *If `--noBackup`:* Prints `[WARN] Backup SKIPPED (--noBackup) - files + DB will be lost forever!` In interactive, asks `Are you sure? Type YES to continue without backup`. If not `YES`, aborts. In `--defaults`, proceeds without extra prompt.
3. *Delete — only after backup:*
   - *Site config:* If `keepVhost=false`, disables and deletes the project's Apache **and/or** Nginx site (whichever exist) and reloads that server. The config is saved in the backup as `vhost.conf`, and `RESTORE.txt` records `Webserver: apache|nginx`.
   - *Hosts:* If `keepHosts=false`, removes only lines that are exactly `127.0.0.1 <host>` (the ones the installers add), after a timestamped backup of `/etc/hosts`. Other hosts such as `my<host>` are never touched; if the host also sits on a shared line, it warns instead of editing it.
   - *DB:* If `keepDb=false`, `mysql -u <dbUser> -p<dbPassword> -e "DROP DATABASE IF EXISTS <dbName>;"`. Else skips.
   - *Files:* If `keepFiles=false` and `<webRoot>` exists, `rm -rf <webRoot>`. Else skips.
4. *Done:* Prints `UNINSTALL DONE: <project>`, backup path if backed up (with list: `files.tar.gz`, `db.sql.gz`, `vhost.conf`, `env.php`, `RESTORE.txt`), and reinstall command: `./install.sh --defaults --platform=<platform> --projectDir=<project>`.

### Flags — Full list
Flag | Effect
`--projectDir=NAME` | **Required** — which project to remove
`--host=HOST` | Host to remove (default: `<project>.magento.com.local`)
`--dbName=NAME` | DB to drop (default: `= projectDir`)
`--dbUser=USER` / `--dbPassword=PASS` | DB credentials (default: `root` / `Magento_2`)
`--keepDb` | Don't drop DB, backup will contain files only
`--keepFiles` | Don't delete files, backup will contain DB only
`--keepVhost` | Don't remove vhost
`--keepHosts` | Don't remove hosts entry
`--backupDir=PATH` | Where to put backup (default: `~/magento-backups`)
`--noBackup` | Skip backup — files + DB lost forever, asks for `YES` confirmation in interactive
### Examples
# Default — auto-backup, then uninstall
./install.sh --uninstall --projectDir=my-project
./uninstall.sh --defaults --projectDir=my-project

# Keep DB, delete files + vhost (re-clone but keep data)
./install.sh --uninstall --projectDir=my-project --keepDb

# Keep files, delete DB + vhost
./install.sh --uninstall --projectDir=my-project --keepFiles

# Custom backup location
./install.sh --uninstall --projectDir=my-project --backupDir=/home/user/backups

# Skip backup (dangerous)
./install.sh --uninstall --projectDir=my-project --noBackup

# Uninstall Magento2 fresh install
./install.sh --uninstall --defaults --platform=magento2 --projectDir=test
### Restore from backup

`./restore.sh --backup=<folder or .zip/.tar.gz> [--projectDir=NAME] [--webServer=...]`

- If the target folder or DB already exists, restore asks (interactive) or needs `--force` (`--defaults`). Either way the current files + DB are **backed up first** with `uninstall.sh` into `~/magento-backups` (or `--backupDir`); if that backup fails, nothing is replaced.
- Site config: if the backup's `vhost.conf` is for the same server as this machine, it is reused (paths, host and PHP-FPM socket rewritten for the new project); otherwise a new site is written for this machine's server.
- Exit code is 1 and the failures are listed if any step failed.

Manual restore:
# From RESTORE.txt — just copy-paste:
sudo tar -xzf ~/magento-backups/my-project-20261214-101500/files.tar.gz -C /var/www/html/
sudo mysql -u root -p -e 'CREATE DATABASE IF NOT EXISTS `my-project`;'
zcat ~/magento-backups/my-project-20261214-101500/db.sql.gz | sudo mysql -u root -p my-project
sudo cp ~/magento-backups/my-project-20261214-101500/vhost.conf /etc/apache2/sites-available/my-project.conf
sudo a2ensite my-project.conf
sudo systemctl reload apache2
echo "127.0.0.1       my-project.magento.com.local" | sudo tee -a /etc/hosts
sudo cp ~/magento-backups/my-project-20261214-101500/env.php /var/www/html/my-project/app/etc/env.php
### What the backup contains
~/magento-backups/my-project-20261214-101500/
  files.tar.gz   <- all code + media + app/etc, WITHOUT var/cache, var/page_cache, generated, pub/static
  db.sql.gz      <- full DB dump, gzipped
  vhost.conf     <- Apache or Nginx site config (RESTORE.txt says which)
  env.php        <- DB credentials + config
  RESTORE.txt    <- copy-paste restore commands
---

## Mode 6: Reinstall — Detailed

Reinstall = backup + uninstall + install in one command.

### Usage
# Via launcher (if reinstall.sh exists and launcher supports --reinstall)
./install.sh --reinstall --platform=existing --projectDir=my-project

# Manual — same thing, two commands
./install.sh --uninstall --defaults --projectDir=my-project
./install.sh --defaults --platform=existing --projectDir=my-project

# Manual — Magento 2 fresh reinstall
./install.sh --uninstall --defaults --projectDir=test
./install.sh --defaults --platform=magento2 --projectDir=test
### What it does

1. Calls `uninstall.sh` with same `--projectDir` + `--dbName` + `--dbPassword` etc. — auto-backups first, then deletes.
2. Calls `install.sh` with same `--platform` + `--projectDir` + other install flags — fresh clone / create-project, install, build.
3. If uninstall fails, reinstall stops, does not proceed to install, so you don't lose backup.

*Tip:* If you want to reinstall but keep DB, use:
./install.sh --uninstall --projectDir=my-project --keepDb
./install.sh --defaults --platform=existing --projectDir=my-project
---

## After Install
# Store
http://test.magento.com.local/

# Admin
http://test.magento.com.local/admin
User: admin / Pass: admin123

# Rebuild after code change
cd /var/www/html/test && ./run.sh

# Update existing repo
cd /var/www/html/my-project && git pull && composer install && ./run.sh
---

## Troubleshooting
Problem | Fix
`composer create-project` 403 | Check `auth.json` next to the scripts (and `/var/www/.config/composer/auth.json`) has valid repo.magento.com keys. For OpenMage, no keys needed. For private Git repo, check `git clone` works manually, check SSH key or GitHub token.
`OpenSearch not running` | `sudo systemctl start opensearch` + check port 9200. Magento 2 only. OpenMage does not need it.
`DB access denied` | Check `--dbUser` / `--dbPassword`, and MySQL `root` password. Try `sudo mysql -u root -p` manually.
`Branch main not found` | Script auto-falls back to `master`, or pass `--branch=your-branch`. Check `git ls-remote --heads <repoUrl>` to see available branches.
`env.php not found` | Pass `--envFile=path/to/env.php` or `--envFile=skip` to use repo's `env.php`. Check `bk/env.php` exists next to script.
`Permission denied / root-owned files` | Scripts run composer/magento as `www-data`, don't run them with `sudo ./install.sh`, run as normal user with sudo inside. If already root-owned, run `sudo chown -R www-data:www-data /var/www/html/<project>` + `sudo find ... -exec chmod g+w`.
`Port 80 already in use` | Apache and Nginx both running? Keep one: `sudo systemctl disable --now nginx` (or `apache2`). Apache: `sudo apache2ctl -S`. Nginx: `sudo nginx -T \| grep server_name`.
`Uninstall didn't delete DB` | You passed `--keepDb`, or DB credentials wrong — check backup `RESTORE.txt` and try `sudo mysql -u root -p -e "SHOW DATABASES;"`.
`Vhost not working / 404` | Apache: check `DocumentRoot` (Magento 2 = `.../pub`, OpenMage = `.../`) and `sudo apache2ctl -S`. Nginx: `sudo nginx -t`, check `/etc/nginx/sites-enabled/<project>.conf` exists and `php<ver>-fpm` is running (`systemctl status php8.3-fpm`); a 502 means PHP-FPM isn't reachable. Check `/etc/hosts` has `127.0.0.1 <host>`.
`Static content missing / blank page` | Run `cd /var/www/html/<project> && ./run.sh` — does `setup:upgrade` + `di:compile` + `static-content:deploy` + `cache:flush`.
`Git shows every file modified` | Run `git config core.fileMode false` in project. Scripts do this automatically for existing repo mode. Cause was `chmod 777` in old scripts.
`Composer install slow / out of memory` | Scripts use `php -d xdebug.mode=off composer ...`. Increase PHP `memory_limit` to `2G` or `-1` in `php.ini`.
---

## File Structure
/var/www/html/magentokit/
  install.sh
  install-magento2.sh
  install-openmage.sh
  install-existing.sh
  uninstall.sh
  reinstall.sh
  restore.sh
  ui.sh
  install-web.sh
  web-ui.py
  site.sh
  common.sh
  README.md
  auth.json           <- your repo.magento.com keys (not committed to git)
  bk/env.php          <- your env.php backup for existing repo mode
  test/               <- Magento 2 fresh install
  openmage/           <- OpenMage fresh install
  my-project/         <- Existing repo clone

~/magento-backups/
  my-project-20261214-101500/
    files.tar.gz
    db.sql.gz
    vhost.conf
    env.php
    RESTORE.txt
---

## Scripts

The scripts themselves are the reference — run any of them with `--help`. Shared helpers (name checks, `/etc/hosts` editing, MySQL login, PHP switching) live in `common.sh`, which every script sources, so keep all the files together in one folder.

## End of README
