#!/usr/bin/env python3
"""
Magento Installer - Web UI
No dependencies, Python stdlib only.
Usage: python3 web-ui.py  (or ./install-web.sh)
Open: http://localhost:8000
Calls: install.sh / uninstall.sh / reinstall.sh / restore.sh in background, streams logs.
Security: listens on 127.0.0.1 by default and every request needs the access token printed
at startup (set TOKEN=... to choose it). HOST=0.0.0.0 exposes it to the network - the token
is then the only thing stopping anyone there from running uninstall (rm -rf + DROP DATABASE).
"""
import subprocess, os, json, threading, time, urllib.parse, secrets, hmac, re
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
SCRIPT_DIR = Path(__file__).parent.resolve()
PORT = int(os.environ.get("PORT", "8000"))
HOST = os.environ.get("HOST", "127.0.0.1")
TOKEN = os.environ.get("TOKEN") or secrets.token_urlsafe(24)
def redact(cmd):
    """Hide password values before a command is shown in the UI or returned by the API."""
    return re.sub(r"(--[A-Za-z]*[Pp]assword=)'(?:[^']|'\\'')*'", r"\1'***'", cmd)
jobs = {}
job_counter = [0]
job_lock = threading.Lock()
def new_job_id():
    with job_lock:
        job_counter[0] += 1
        return f"job-{job_counter[0]}-{int(time.time())}"
LOG_LIMIT = 2_000_000   # keep the last ~2 MB of output per job
MAX_JOBS = 50           # forget the oldest finished jobs beyond this
def busy():
    """True while a job is queued or running: two jobs at once collide on apt/dpkg locks and on /var/www/html."""
    return any(j["status"] in ("queued", "running") for j in jobs.values())
def prune_jobs():
    done = [k for k, j in jobs.items() if j["status"] not in ("queued", "running")]
    for k in done[:max(0, len(jobs) - MAX_JOBS)]: jobs.pop(k, None)
def run_job(job_id, cmd):
    jobs[job_id]["status"] = "running"; jobs[job_id]["log"] = ""
    try:
        p = subprocess.Popen(cmd, cwd=str(SCRIPT_DIR), shell=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        for line in p.stdout:
            log = jobs[job_id]["log"] + line
            if len(log) > LOG_LIMIT: log = "[... earlier output trimmed ...]\n" + log[-LOG_LIMIT:]
            jobs[job_id]["log"] = log
        p.wait(); jobs[job_id]["status"] = "done" if p.returncode == 0 else "failed"; jobs[job_id]["code"] = p.returncode
    except Exception as e:
        jobs[job_id]["status"] = "failed"; jobs[job_id]["log"] += f"\n[ERROR] {e}\n"
    jobs[job_id]["finished"] = time.time()
HTML = r"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Magento Installer</title>
<style>
*{box-sizing:border-box} body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;margin:0;background:#0f172a;color:#e2e8f0}
header{background:#1e293b;padding:16px 20px;display:flex;justify-content:space-between;align-items:center;position:sticky;top:0}
header h1{margin:0;font-size:20px} header span{font-size:12px;color:#94a3b8}
main{max-width:900px;margin:0 auto;padding:20px}
.tabs{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:16px}
.tab{padding:10px 16px;border-radius:999px;border:1px solid #334155;background:#1e293b;color:#e2e8f0;cursor:pointer;font-weight:600}
.tab.active{background:#7c3aed;border-color:#7c3aed}
.card{background:#1e293b;border:1px solid #334155;border-radius:16px;padding:20px;margin-bottom:16px}
.card h2{margin:0 0 4px;font-size:18px} .card p{margin:0 0 16px;color:#94a3b8;font-size:14px}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:12px}
@media(max-width:640px){.grid{grid-template-columns:1fr}}
label{font-size:13px;color:#cbd5e1;display:block;margin-bottom:4px}
input,select{width:100%;padding:10px 12px;border-radius:10px;border:1px solid #334155;background:#0f172a;color:#fff;font-size:14px}
input:focus,select:focus{outline:2px solid #7c3aed;border-color:#7c3aed}
.check{display:flex;gap:8px;align-items:center;background:#0f172a;border:1px solid #334155;border-radius:10px;padding:10px 12px}
.check input{width:auto}
.btn{width:100%;padding:14px;border:0;border-radius:12px;font-weight:700;font-size:16px;cursor:pointer}
.btn-install{background:#7c3aed;color:#fff} .btn-uninstall{background:#dc2626;color:#fff} .btn-reinstall{background:#ea580c;color:#fff} .btn:disabled{opacity:.5}
.badge{display:inline-block;padding:4px 10px;border-radius:999px;font-size:12px;font-weight:700}
.badge-running{background:#f59e0b;color:#000} .badge-done{background:#22c55e;color:#000} .badge-failed{background:#ef4444;color:#fff}
#log{background:#000;color:#a7f3d0;padding:16px;border-radius:12px;white-space:pre-wrap;word-break:break-word;max-height:420px;overflow:auto;font-family:ui-monospace,Menlo,monospace;font-size:12px;line-height:1.5}
.small{font-size:12px;color:#94a3b8}
.row{display:flex;gap:10px} .row .btn{flex:1}
details{margin-top:12px} summary{cursor:pointer;font-weight:600}
</style></head>
<body>
<header><h1>Magento Installer</h1><span>Web UI • Logs live</span></header>
<main>
<div class="tabs" id="tabs">
  <button class="tab active" data-tab="magento2">Magento 2 Fresh</button>
  <button class="tab" data-tab="openmage">OpenMage Fresh</button>
  <button class="tab" data-tab="existing">Existing Repo</button>
  <button class="tab" data-tab="both">Both Fresh</button>
  <button class="tab" data-tab="uninstall">Uninstall</button>
  <button class="tab" data-tab="reinstall">Reinstall</button>
  <button class="tab" data-tab="restore">Restore</button>
  <button class="tab" data-tab="production">Production</button>
</div>
<section class="card" data-panel="magento2">
  <h2>Magento 2.4.7-p3 — Fresh Install</h2><p>PHP 8.3 • OpenSearch • DocumentRoot <code>.../pub</code></p>
  <div class="grid">
    <div><label>Project Dir (also DB name)</label><input id="m2-project" value="my-project"></div>
    <div><label>Host</label><input id="m2-host" value="my-project.magento.com.local"></div>
    <div><label>DB Password</label><input id="m2-dbpass" type="password" value="Magento_2"></div>
    <div><label>Admin User</label><input id="m2-adminuser" value="admin"></div>
    <div><label>Admin Password</label><input id="m2-adminpass" type="password" value="admin123"></div>
    <div><label>Admin Email</label><input id="m2-adminemail" value="admin@your-domain.com"></div>
    <div><label>Language</label><input id="m2-lang" value="en_US"></div>
    <div><label>Currency</label><input id="m2-currency" value="USD"></div>
    <div><label>Timezone</label><input id="m2-tz" value="America/Chicago"></div>
    <div><label>Web server</label><select id="m2-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
  </div><br>
  <div class="grid">
    <label class="check"><input type="checkbox" id="m2-local" checked> Local mode (disable 2FA)</label>
    <label class="check"><input type="checkbox" id="m2-sample" checked> Install sample data</label>
  </div><br>
  <details><summary>Production (Redis / RabbitMQ / production mode)</summary>
  <div class="grid">
    <label class="check"><input type="checkbox" id="m2-prod"> Production install (2FA on, no sample data, cron, pre-production check)</label>
    <div><label>Cache + sessions</label><select id="m2-cache"><option value="">default (Redis if production, else none)</option><option value="redis">Redis</option><option value="valkey">Valkey</option><option value="none">None (files + DB)</option></select></div>
    <div><label>Redis DBs: cache page session</label><input id="m2-redisdbs" value="0 1 2"></div>
    <div><label>RabbitMQ</label><select id="m2-mq"><option value="">default (yes if production)</option><option value="true">Yes</option><option value="false">No (MySQL queue)</option></select></div>
    <label class="check"><input type="checkbox" id="m2-ssl"> HTTPS with Let's Encrypt (Host must be a public domain pointing here)</label>
    <div><label>Let's Encrypt email</label><input id="m2-sslemail" placeholder="you@yourdomain"></div>
  </div></details><br>
  <button class="btn btn-install" onclick="doInstall('magento2')">Install Magento 2</button>
</section>
<section class="card" data-panel="openmage" style="display:none">
  <h2>OpenMage LTS — Fresh Install</h2><p>PHP 8.1 • No OpenSearch • DocumentRoot <code>.../</code></p>
  <div class="grid">
    <div><label>Project Dir</label><input id="om-project" value="openmage"></div>
    <div><label>Host</label><input id="om-host" value="openmage.magento.com.local"></div>
    <div><label>DB Password</label><input id="om-dbpass" type="password" value="Magento_2"></div>
    <div><label>Admin User</label><input id="om-adminuser" value="admin"></div>
    <div><label>Admin Password</label><input id="om-adminpass" type="password" value="admin123"></div>
    <div><label>Admin Email</label><input id="om-adminemail" value="admin@your-domain.com"></div>
    <div><label>Web server</label><select id="om-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
  </div><br>
  <label class="check"><input type="checkbox" id="om-sample" checked> Install sample data</label>
  <label class="check"><input type="checkbox" id="om-ssl"> HTTPS with Let's Encrypt</label>
  <div><label>Let's Encrypt email</label><input id="om-sslemail" placeholder="you@yourdomain"></div><br>
  <button class="btn btn-install" onclick="doInstall('openmage')">Install OpenMage</button>
</section>
<section class="card" data-panel="existing" style="display:none">
  <h2>Existing Repo — Clone Git</h2><p>Clone → composer install → setup:upgrade. Does NOT drop DB.</p>
  <div class="grid">
    <div><label>Project Dir</label><input id="ex-project" value="my-project"></div>
    <div><label>Host</label><input id="ex-host" value="my-project.magento.com.local"></div>
    <div style="grid-column:1/-1"><label>Git Repo URL</label><input id="ex-repo" value="https://github.com/your-org/your-repo.git"></div>
    <div><label>Branch</label><input id="ex-branch" value="main"></div>
    <div><label>Env file to copy</label><input id="ex-env" value="bk/env.php"></div>
    <div><label>DB Password</label><input id="ex-dbpass" type="password" value="Magento_2"></div>
    <div><label>Web server</label><select id="ex-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
  </div><br>
  <div class="grid">
    <label class="check"><input type="checkbox" id="ex-skipComposer"> Skip composer install</label>
    <label class="check"><input type="checkbox" id="ex-skipDb"> Skip DB create</label>
    <label class="check"><input type="checkbox" id="ex-skipVhost"> Skip vhost/hosts</label>
  </div><br>
  <details><summary>Production (Redis / RabbitMQ / production mode)</summary>
  <div class="grid">
    <label class="check"><input type="checkbox" id="ex-prod"> Production install (2FA on, no sample data, cron, pre-production check)</label>
    <div><label>Cache + sessions</label><select id="ex-cache"><option value="">default (Redis if production, else none)</option><option value="redis">Redis</option><option value="valkey">Valkey</option><option value="none">None (files + DB)</option></select></div>
    <div><label>Redis DBs: cache page session</label><input id="ex-redisdbs" value="0 1 2"></div>
    <div><label>RabbitMQ</label><select id="ex-mq"><option value="">default (yes if production)</option><option value="true">Yes</option><option value="false">No (MySQL queue)</option></select></div>
    <label class="check"><input type="checkbox" id="ex-ssl"> HTTPS with Let's Encrypt (Host must be a public domain pointing here)</label>
    <div><label>Let's Encrypt email</label><input id="ex-sslemail" placeholder="you@yourdomain"></div>
  </div></details><br>
  <button class="btn btn-install" onclick="doInstall('existing')">Install Existing Repo</button>
</section>
<section class="card" data-panel="both" style="display:none">
  <h2>Both Fresh — Magento 2 + OpenMage</h2><p>Use different project names, otherwise second overwrites first.</p>
  <div class="grid">
    <div><label>Magento 2 Project</label><input id="both-m2" value="magento2"></div>
    <div><label>OpenMage Project</label><input id="both-om" value="openmage"></div>
    <div><label>Web server</label><select id="both-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
  </div><br>
  <button class="btn btn-install" onclick="doInstall('both')">Install Both</button>
</section>
<section class="card" data-panel="production" style="display:none">
  <h2>Production — Services + Pre-production Check</h2><p>For an installed Magento 2 project: add Redis/Valkey + RabbitMQ (written to env.php), optionally switch to production mode. The check only reads, it changes nothing.</p>
  <div class="grid">
    <div><label>Project Dir *</label><input id="pr-project" value="my-project"></div>
    <div><label>Cache + sessions</label><select id="pr-cache"><option value="redis">Redis</option><option value="valkey">Valkey</option><option value="none">None (files + DB)</option></select></div>
    <div><label>Redis DBs: cache page session</label><input id="pr-redisdbs" value="0 1 2"></div>
    <div><label>RabbitMQ</label><select id="pr-mq"><option value="true">Yes</option><option value="false">No (MySQL queue)</option></select></div>
    <label class="check"><input type="checkbox" id="pr-prod"> Also switch to production (maintenance mode while it compiles)</label>
    <label class="check"><input type="checkbox" id="pr-strict"> Check: count warnings as failures (--strict)</label>
  </div><br>
  <div class="row"><button class="btn btn-install" onclick="doServices()">Set up services</button> <button class="btn btn-reinstall" onclick="doPreprod()">Run pre-production check</button></div>
  <h2 style="margin-top:20px">HTTPS (Let's Encrypt)</h2><p>DNS for the domain must point at this server and port 80 must be reachable from the internet.</p>
  <div class="grid">
    <div><label>Public domain *</label><input id="pr-sslhost" placeholder="shop.example.com"></div>
    <div><label>Email for expiry notices *</label><input id="pr-sslemail" placeholder="you@yourdomain"></div>
  </div><br>
  <button class="btn btn-install" onclick="doSsl()">Get certificate + switch to HTTPS</button>
</section>
<section class="card" data-panel="uninstall" style="display:none">
  <h2>Uninstall — Backup First, Then Delete</h2><p>Backup is ON by default. Creates files.tar.gz + files.zip + db.sql.gz + db.zip. Type project name to confirm.</p>
  <div class="grid">
    <div><label>Project Dir to Uninstall *</label><input id="un-project" value="my-project"></div>
    <div><label>Host to Remove</label><input id="un-host" value="my-project.magento.com.local"></div>
    <div><label>DB to Drop</label><input id="un-db" value="my-project"></div>
    <div><label>Backup Dir</label><input id="un-backupdir" placeholder="~/magento-backups (default)"></div>
    <div style="grid-column:1/-1"><label>Type project name to confirm *</label><input id="un-confirm" placeholder="Type exactly: my-project"></div>
  </div><br>
  <div class="grid">
    <label class="check"><input type="checkbox" id="un-keepDb"> Keep DB</label>
    <label class="check"><input type="checkbox" id="un-keepFiles"> Keep files</label>
    <label class="check"><input type="checkbox" id="un-keepVhost"> Keep vhost</label>
    <label class="check"><input type="checkbox" id="un-keepHosts"> Keep hosts entry</label>
    <label class="check" style="border-color:#ef4444"><input type="checkbox" id="un-noBackup"> SKIP backup (dangerous!)</label>
  </div><br>
  <button class="btn btn-uninstall" onclick="doUninstall()">Uninstall (Backup + Delete)</button>
</section>
<section class="card" data-panel="reinstall" style="display:none">
  <h2>Reinstall — Backup + Uninstall + Install</h2><p>Same as uninstall + install in one click.</p>
  <div class="grid">
    <div><label>Platform</label><select id="re-platform"><option value="existing">Existing Repo</option><option value="magento2">Magento 2 Fresh</option><option value="openmage">OpenMage Fresh</option></select></div>
    <div><label>Project Dir</label><input id="re-project" value="my-project"></div>
    <div><label>Repo URL (existing only)</label><input id="re-repo" value="https://github.com/your-org/your-repo.git"></div>
    <div><label>Branch</label><input id="re-branch" value="main"></div>
    <div><label>DB Password</label><input id="re-dbpass" type="password" value="Magento_2"></div>
    <div><label>Web server</label><select id="re-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
    <div style="grid-column:1/-1"><label>Type project name to confirm *</label><input id="re-confirm" placeholder="Type exactly: my-project"></div>
  </div><br>
  <label class="check"><input type="checkbox" id="re-keepDb"> Keep DB on reinstall</label><br>
  <button class="btn btn-reinstall" onclick="doReinstall()">Reinstall</button>
</section>
<section class="card" data-panel="restore" style="display:none">
  <h2>Restore Backup — Same or Different Machine</h2><p>Restores files + DB + vhost + env.php. Handles .tar.gz / .zip / .sql.gz / .sql</p>
  <div class="grid">
    <div style="grid-column:1/-1"><label>Backup Path (folder or file) *</label><input id="rs-backup" value="~/magento-backups/my-project-20261214-101500" placeholder="~/magento-backups/my-project-20261214-101500 or /tmp/my-project-backup.zip"></div>
    <div><label>Restore to Project Dir *</label><input id="rs-project" value="my-project"></div>
    <div><label>Host</label><input id="rs-host" value="my-project.magento.com.local"></div>
    <div><label>DB Name</label><input id="rs-db" value="my-project"></div>
    <div><label>DB Password (THIS machine)</label><input id="rs-dbpass" type="password" value="Magento_2"></div>
    <div><label>Web server</label><select id="rs-ws"><option value="auto">auto (running/installed, else Apache)</option><option value="apache">Apache (mod_php)</option><option value="nginx">Nginx (PHP-FPM)</option></select></div>
  </div><br>
  <div class="grid">
    <label class="check"><input type="checkbox" id="rs-skipDb"> Skip DB restore</label>
    <label class="check"><input type="checkbox" id="rs-skipFiles"> Skip files restore</label>
    <label class="check"><input type="checkbox" id="rs-skipVhost"> Skip vhost/hosts</label>
    <label class="check"><input type="checkbox" id="rs-skipBuild"> Skip rebuild</label>
    <label class="check"><input type="checkbox" id="rs-force" checked> Replace existing project/DB (backed up first)</label>
  </div><br>
  <button class="btn" style="background:#059669;color:#fff" onclick="doRestore()">Restore Backup</button>
  <p class="small">Tip: On a different machine, upload the backup folder to /tmp/ first via scp, then paste its path here.<br><code>scp -r ~/magento-backups/my-project-.../ user@new-machine:/tmp/</code></p>
</section>
<div class="card">
  <h2>Live Log <span id="statusBadge" class="badge">Idle</span></h2>
  <p>Job will run in background. You can switch tabs, log keeps updating.</p>
  <div class="row"><button class="btn" style="background:#334155;color:#fff" onclick="refreshLog()">Refresh Log</button><button class="btn" style="background:#334155;color:#fff" onclick="clearLog()">Clear</button></div>
  <br><div id="log">No job yet. Fill a form above and click Install / Uninstall / Reinstall / Restore.</div>
</div>
</main>
<script>
const TOKEN=__TOKEN__;
let currentJob=null, pollTimer=null;
document.querySelectorAll('.tab').forEach(b=>b.onclick=()=>{
  document.querySelectorAll('.tab').forEach(x=>x.classList.remove('active')); b.classList.add('active');
  document.querySelectorAll('[data-panel]').forEach(p=>p.style.display=p.dataset.panel===b.dataset.tab?'block':'none');
});
function v(id){return document.getElementById(id).value.trim()}
function c(id){return document.getElementById(id).checked}
function prod(px){ return {production:c(px+'-prod'),cacheServer:v(px+'-cache'),redisDbs:v(px+'-redisdbs'),rabbitmq:v(px+'-mq'),...ssl(px)}; }
function ssl(px){ const el=document.getElementById(px+'-ssl'); return el&&el.checked?{ssl:true,sslEmail:v(px+'-sslemail')}:{}; }
async function post(path,data){ const r=await fetch(path,{method:'POST',headers:{'Content-Type':'application/json','X-Token':TOKEN},body:JSON.stringify(data)}); const j=await r.json(); if(!r.ok){alert(j.error||('HTTP '+r.status)); throw new Error(j.error)} return j; }
function startPoll(job){ currentJob=job; clearInterval(pollTimer); pollTimer=setInterval(refreshLog,1500); refreshLog(); }
async function refreshLog(){
  if(!currentJob) return;
  const r=await fetch('/api/job?id='+encodeURIComponent(currentJob),{headers:{'X-Token':TOKEN}}); const j=await r.json();
  const badge=document.getElementById('statusBadge');
  badge.textContent=j.status + (j.code!==undefined?' ('+j.code+')':'');
  badge.className='badge '+(j.status==='running'?'badge-running':j.status==='done'?'badge-done':'badge-failed');
  const logEl=document.getElementById('log'); const wasBottom=logEl.scrollTop+logEl.clientHeight>=logEl.scrollHeight-20;
  logEl.textContent=j.log||'(no output yet...)'; if(wasBottom) logEl.scrollTop=logEl.scrollHeight;
  if(j.status!=='running'){clearInterval(pollTimer)}
}
function clearLog(){document.getElementById('log').textContent='Cleared.'}
async function doInstall(platform){
  let data={platform};
  if(platform==='magento2'){ data={platform,projectDir:v('m2-project'),host:v('m2-host'),dbPassword:v('m2-dbpass'),adminUser:v('m2-adminuser'),adminPassword:v('m2-adminpass'),adminEmail:v('m2-adminemail'),language:v('m2-lang'),currency:v('m2-currency'),timezone:v('m2-tz'),webServer:v('m2-ws'),local:c('m2-local'),sampledata:c('m2-sample'),...prod('m2')}; if(data.production&&(data.local||data.sampledata)&&!confirm('Production install with local mode / sample data ticked - continue anyway?'))return; }
  else if(platform==='openmage'){ data={platform,projectDir:v('om-project'),host:v('om-host'),dbPassword:v('om-dbpass'),adminUser:v('om-adminuser'),adminPassword:v('om-adminpass'),adminEmail:v('om-adminemail'),webServer:v('om-ws'),sampledata:c('om-sample'),...ssl('om')}; }
  else if(platform==='existing'){ data={platform,projectDir:v('ex-project'),host:v('ex-host'),repoUrl:v('ex-repo'),branch:v('ex-branch'),envFile:v('ex-env'),dbPassword:v('ex-dbpass'),webServer:v('ex-ws'),skipComposer:c('ex-skipComposer'),skipDbCreate:c('ex-skipDb'),skipVhost:c('ex-skipVhost'),...prod('ex')}; }
  else if(platform==='both'){ data={platform,m2Project:v('both-m2'),omProject:v('both-om'),webServer:v('both-ws')}; }
  if(!data.projectDir && platform!=='both'){alert('Project Dir is required');return}
  const j=await post('/api/install',data); startPoll(j.job_id);
}
async function doUninstall(){
  const proj=v('un-project'), conf=v('un-confirm');
  if(!proj){alert('Project is required');return}
  if(conf!==proj){alert("Type '"+proj+"' exactly to confirm uninstall.");return}
  const data={projectDir:proj,host:v('un-host'),dbName:v('un-db'),backupDir:v('un-backupdir'),keepDb:c('un-keepDb'),keepFiles:c('un-keepFiles'),keepVhost:c('un-keepVhost'),keepHosts:c('un-keepHosts'),noBackup:c('un-noBackup')};
  const j=await post('/api/uninstall',data); startPoll(j.job_id);
}
async function doReinstall(){
  const proj=v('re-project'), conf=v('re-confirm');
  if(!proj){alert('Project is required');return}
  if(conf!==proj){alert("Type '"+proj+"' exactly to confirm reinstall.");return}
  const data={platform:v('re-platform'),projectDir:proj,repoUrl:v('re-repo'),branch:v('re-branch'),dbPassword:v('re-dbpass'),webServer:v('re-ws'),keepDb:c('re-keepDb')};
  const j=await post('/api/reinstall',data); startPoll(j.job_id);
}
async function doRestore(){
  const backup=v('rs-backup'), proj=v('rs-project');
  if(!backup){alert('Backup path is required');return}
  if(!proj){alert('Project Dir is required');return}
  const data={backup,projectDir:proj,host:v('rs-host'),dbName:v('rs-db'),dbPassword:v('rs-dbpass'),webServer:v('rs-ws'),skipDb:c('rs-skipDb'),skipFiles:c('rs-skipFiles'),skipVhost:c('rs-skipVhost'),skipBuild:c('rs-skipBuild'),force:c('rs-force')};
  const j=await post('/api/restore',data); startPoll(j.job_id);
}
async function doServices(){
  const proj=v('pr-project'); if(!proj){alert('Project Dir is required');return}
  const d={projectDir:proj,...prod('pr')}; if(d.production&&!confirm('Switch '+proj+' to production? The store is in maintenance mode while it compiles.'))return;
  const j=await post('/api/services',d); startPoll(j.job_id);
}
async function doSsl(){
  const proj=v('pr-project'), host=v('pr-sslhost'), email=v('pr-sslemail');
  if(!proj||!host||!email){alert('Project Dir, domain and email are required');return}
  const j=await post('/api/ssl',{projectDir:proj,host,sslEmail:email}); startPoll(j.job_id);
}
async function doPreprod(){
  const proj=v('pr-project'); if(!proj){alert('Project Dir is required');return}
  const j=await post('/api/preprod',{projectDir:proj,strict:c('pr-strict')}); startPoll(j.job_id);
}
['m2-project','om-project','ex-project','un-project','re-project','rs-project'].forEach(id=>{
  const el=document.getElementById(id); if(!el) return;
  el.addEventListener('input',()=>{
    const p=el.value.trim(); if(!p) return;
    const prefix=id.split('-')[0];
    const hostMap={'m2':'m2-host','om':'om-host','ex':'ex-host','un':'un-host','re':null,'rs':'rs-host'};
    const dbMap={'un':'un-db','rs':'rs-db'};
    if(hostMap[prefix]){const h=document.getElementById(hostMap[prefix]); if(h) h.value=p+'.magento.com.local'}
    if(dbMap[prefix]){const d=document.getElementById(dbMap[prefix]); if(d) d.value=p}
  });
});
</script></body></html>
"""
def prod_args(data):
    """--production / Redis / RabbitMQ flags from the form (empty values = the script's own defaults)."""
    out = ""
    if data.get("production"): out += " --production"
    cs = str(data.get("cacheServer", ""))
    if cs in ("redis", "valkey", "none"): out += f" --cacheServer={cs}"
    dbs = str(data.get("redisDbs", "")).split()
    if cs != "none" and len(dbs) == 3 and all(d.isdigit() and int(d) < 16 for d in dbs):
        out += f" --redisCacheDb={dbs[0]} --redisPageDb={dbs[1]} --redisSessionDb={dbs[2]}"
    mq = str(data.get("rabbitmq", ""))
    if mq in ("true", "false"): out += f" --rabbitmq={mq}"
    if data.get("ssl"): out += f" --ssl=true --sslEmail={shell_quote(data.get('sslEmail',''))}"
    return out
def home_path(p):
    """Expand a leading ~ (the scripts get it single-quoted, so the shell would not)."""
    return os.path.expanduser(str(p).strip()) if p else ""
def shell_quote(s):
    return "'" + str(s).replace("'", "'\\''") + "'"
def token_ok(given):
    return bool(given) and hmac.compare_digest(str(given), TOKEN)
class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def origin_ok(self):
        # Browsers send Origin on cross-site requests: reject any page not served by this server
        origin = self.headers.get("Origin")
        return origin is None or origin == f"http://{self.headers.get('Host','')}"
    def api_allowed(self):
        # Custom header => a cross-site page can't send it without a CORS preflight, which we never answer
        if not self.origin_ok() or not token_ok(self.headers.get("X-Token")):
            self.send_json({"error": "forbidden - open the URL with ?token=... printed in the terminal"}, 403); return False
        return True
    def do_GET(self):
        url = urllib.parse.urlparse(self.path); q = urllib.parse.parse_qs(url.query)
        if url.path == "/":
            if not token_ok(q.get("token",[""])[0]):
                self.send_response(403); self.send_header("Content-Type","text/plain"); self.end_headers()
                self.wfile.write(b"Forbidden: open the URL with ?token=... printed in the terminal where web-ui.py runs.\n"); return
            page = HTML.replace("__TOKEN__", json.dumps(TOKEN))
            self.send_response(200); self.send_header("Content-Type","text/html"); self.send_header("Referrer-Policy","no-referrer"); self.send_header("Cache-Control","no-store"); self.end_headers(); self.wfile.write(page.encode()); return
        if url.path == "/api/job":
            if not self.api_allowed(): return
            jid = q.get("id",[""])[0]
            j = jobs.get(jid, {"status":"not-found","log":"Job not found"}); self.send_json(j); return
        if url.path == "/api/jobs":
            if not self.api_allowed(): return
            self.send_json({k:{"status":v["status"],"cmd":v.get("cmd","")} for k,v in jobs.items()}); return
        self.send_response(404); self.end_headers()
    def send_json(self, obj, status=200):
        data = json.dumps(obj).encode(); self.send_response(status); self.send_header("Content-Type","application/json"); self.end_headers(); self.wfile.write(data)
    def do_POST(self):
        if not self.api_allowed(): return
        length = int(self.headers.get("Content-Length",0)); body = self.rfile.read(length) if length else b"{}"
        try: data = json.loads(body.decode() or "{}")
        except: data = {}
        with job_lock:
            if busy():
                self.send_json({"error": "Another job is still running - wait for it to finish."}, 409); return
            prune_jobs()
        job_id = new_job_id(); cmd = ""
        ws = data.get("webServer", "auto"); ws = ws if ws in ("auto", "apache", "nginx") else "auto"
        if self.path == "/api/install":
            platform = data.get("platform","magento2")
            if platform == "both":
                m2 = shell_quote(data.get("m2Project","magento2")); om = shell_quote(data.get("omProject","openmage"))
                cmd = f"./install-magento2.sh --defaults --projectDir={m2} && ./install-openmage.sh --defaults --projectDir={om}"
            elif platform == "magento2":
                cmd = (f"./install-magento2.sh --defaults --projectDir={shell_quote(data.get('projectDir','my-project'))} --host={shell_quote(data.get('host',''))} --dbPassword={shell_quote(data.get('dbPassword','Magento_2'))} --adminUser={shell_quote(data.get('adminUser','admin'))} --adminPassword={shell_quote(data.get('adminPassword','admin123'))} --adminEmail={shell_quote(data.get('adminEmail','admin@your-domain.com'))} --language={shell_quote(data.get('language','en_US'))} --currency={shell_quote(data.get('currency','USD'))} --timezone={shell_quote(data.get('timezone','America/Chicago'))} --local={'true' if data.get('local') else 'false'} --sampledata={'true' if data.get('sampledata') else 'false'}" + prod_args(data))
            elif platform == "openmage":
                cmd = (f"./install-openmage.sh --defaults --projectDir={shell_quote(data.get('projectDir','openmage'))} --host={shell_quote(data.get('host',''))} --dbPassword={shell_quote(data.get('dbPassword','Magento_2'))} --adminUser={shell_quote(data.get('adminUser','admin'))} --adminPassword={shell_quote(data.get('adminPassword','admin123'))} --adminEmail={shell_quote(data.get('adminEmail','admin@your-domain.com'))} --sampledata={'true' if data.get('sampledata') else 'false'}" + prod_args({"ssl": data.get("ssl"), "sslEmail": data.get("sslEmail")}))
            elif platform == "existing":
                cmd = (f"./install-existing.sh --defaults --projectDir={shell_quote(data.get('projectDir','my-project'))} --repoUrl={shell_quote(data.get('repoUrl',''))} --branch={shell_quote(data.get('branch','main'))} --host={shell_quote(data.get('host',''))} --dbPassword={shell_quote(data.get('dbPassword','Magento_2'))} --envFile={shell_quote(data.get('envFile','bk/env.php'))} " + ("--skipComposer " if data.get("skipComposer") else "") + ("--skipDbCreate " if data.get("skipDbCreate") else "") + ("--skipVhost " if data.get("skipVhost") else "") + prod_args(data))
        elif self.path == "/api/services":
            cmd = f"./services.sh --defaults --projectDir={shell_quote(data.get('projectDir',''))}" + prod_args(data)
        elif self.path == "/api/ssl":
            cmd = f"./ssl.sh --projectDir={shell_quote(data.get('projectDir',''))} --host={shell_quote(data.get('host',''))} --sslEmail={shell_quote(data.get('sslEmail',''))}"
        elif self.path == "/api/preprod":
            cmd = f"./preprod-check.sh --projectDir={shell_quote(data.get('projectDir',''))}" + (" --strict" if data.get("strict") else "")
        elif self.path == "/api/uninstall":
            cmd = (f"./uninstall.sh --defaults --projectDir={shell_quote(data.get('projectDir',''))} --host={shell_quote(data.get('host',''))} --dbName={shell_quote(data.get('dbName',''))} " + (f"--backupDir={shell_quote(home_path(data.get('backupDir')))} " if data.get('backupDir') else "") + ("--keepDb " if data.get("keepDb") else "") + ("--keepFiles " if data.get("keepFiles") else "") + ("--keepVhost " if data.get("keepVhost") else "") + ("--keepHosts " if data.get("keepHosts") else "") + ("--noBackup " if data.get("noBackup") else ""))
        elif self.path == "/api/reinstall":
            cmd = (f"./reinstall.sh --defaults --platform={shell_quote(data.get('platform','existing'))} --projectDir={shell_quote(data.get('projectDir',''))} --repoUrl={shell_quote(data.get('repoUrl',''))} --branch={shell_quote(data.get('branch','main'))} --dbPassword={shell_quote(data.get('dbPassword','Magento_2'))} " + ("--keepDb " if data.get("keepDb") else ""))
        elif self.path == "/api/restore":
            cmd = (f"./restore.sh --defaults --backup={shell_quote(home_path(data.get('backup','')))} --projectDir={shell_quote(data.get('projectDir',''))} --host={shell_quote(data.get('host',''))} --dbName={shell_quote(data.get('dbName',''))} --dbPassword={shell_quote(data.get('dbPassword','Magento_2'))} " + ("--skipDb " if data.get("skipDb") else "") + ("--skipFiles " if data.get("skipFiles") else "") + ("--skipVhost " if data.get("skipVhost") else "") + ("--skipBuild " if data.get("skipBuild") else "") + ("--force " if data.get("force") else ""))
        else:
            self.send_response(404); self.end_headers(); return
        if self.path in ("/api/install", "/api/reinstall", "/api/restore"):
            if " && " in cmd:   # "both": two installer calls
                cmd = cmd.replace(" && ", f" --webServer={ws} && ") + f" --webServer={ws}"
            else:
                cmd = cmd.rstrip() + f" --webServer={ws}"
        jobs[job_id] = {"status":"queued","log":"","cmd":redact(cmd),"started":time.time(),"code":None}
        threading.Thread(target=run_job, args=(job_id, cmd), daemon=True).start()
        self.send_json({"job_id": job_id, "cmd": redact(cmd)})
if __name__ == "__main__":
    shown = "localhost" if HOST in ("127.0.0.1", "localhost") else HOST
    print("Magento Installer Web UI"); print(f"Listening on {HOST}:{PORT}")
    if HOST not in ("127.0.0.1", "localhost", "::1"): print("WARNING: reachable from the network - anyone with the token can run install/uninstall")
    print(f"Open: http://{shown}:{PORT}/?token={TOKEN}"); print("Press Ctrl+C to stop"); print(f"Scripts dir: {SCRIPT_DIR}", flush=True)
    HTTPServer((HOST, PORT), Handler).serve_forever()