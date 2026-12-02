# CRM deployment — hand-over notes

## Client's Description
<img width="1043" height="911" alt="image" src="https://github.com/user-attachments/assets/7e420e3f-1f4c-4782-aba8-9fa3753662de" />

### Have a look at the project here: https://www.freelancer.com/projects/docker/Dockerized-CRM-Server-Setup/details

One command takes a fresh Linux server to a CRM running over HTTPS, with Let's Encrypt
certificates that renew themselves and no secret hard-coded anywhere.

The sample CRM is **Odoo 18 Community** with a small custom addon (`license_api`) standing in
for the client's own auth/licensing API. To deploy a different app, replace `Dockerfile` and the
`addons/` folder; the rest of the stack (Postgres, Caddy, `.env`, `install.sh`) stays the same.

<img width="1920" height="1080" alt="Image" src="https://github.com/user-attachments/assets/3711952b-18ed-4022-9575-9a5dcb071aea" />

## What was asked for, and what this repo delivers

| Client requirement | Delivered as |
|---|---|
| `docker-compose.yml` with an **app** container (CRM + auth/licensing API) and a **db** container (PostgreSQL, persistent storage) | `docker-compose.yaml` — the `odoo` service (built from the included `Dockerfile`, with the `license_api` addon baked in) and the `db` service (`postgres:16`, data in a named volume) |
| Caddy reverse proxy with automatic Let's Encrypt provisioning and renewal; all non-TLS traffic redirected to HTTPS | The `caddy` service, configured by the 3-line `Caddyfile`; HTTP to HTTPS redirect and renewal are Caddy's default behaviour |
| One `.env` file with every secret/setting, used consistently by every container and Caddy | `.env` (never committed) holds `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `DOMAIN`; `docker-compose.yaml` and the `Caddyfile` both reference it with `${VARIABLE}` |
| Install script to take a fresh Linux host to running, including installing Docker | `install.sh` — see **Quick start** below |
| Short README / hand-over notes | This file |
| Runs on standard x86_64 Linux, no cloud-specific abstractions | The stack was built and tested on an AWS EC2 Ubuntu box used only as a plain Linux server; nothing in the repo depends on AWS |

### A note on "session secret":   
the brief lists it as an example of a setting `.env` should hold.
Odoo manages its own sessions and has no such setting, so it isn't present here. If the real CRM
needs one, add it to `.env` and `.env.example` the same way the other variables are added (see
**Adding a new setting** below).

```
Browser
    ↓
    HTTPS
        ↓ 
        Caddy (80/443)
            ↓
            odoo (CRM + license API)
                ↓
                db (PostgreSQL) 
                    ↓
                    volume

one `.env` file feeds all three containers and Caddy
```

| Service | Image | Job |
|---|---|---|
| `caddy` | `caddy:2` | Reverse proxy, automatic HTTPS, HTTP to HTTPS redirect |
| `odoo` | built from `Dockerfile` | The CRM plus the license/auth API addon |
| `db` | `postgres:16` | PostgreSQL with persistent storage (named volume) |

## Requirements

- A Linux x86_64 server (Ubuntu or Debian) — 2 GB RAM / 20 GB disk is comfortable
- A domain name whose **A record points at the server's public IP**
- Ports **22, 80 and 443** open in the server's firewall / cloud security group — nothing else
- Nothing already listening on ports 80/443 (stop any existing nginx/apache first)

## Quick start

```bash
git clone <your-repo-url> crm-docker-deploy
cd crm-docker-deploy
bash install.sh your.domain.example
```

`install.sh` takes the host from zero to running:

1. Creates `.env` from `.env.example` if it doesn't exist yet. Any value still left as a
   placeholder (`POSTGRES_DB`, `POSTGRES_USER`) is filled with a sensible default, and
   `POSTGRES_PASSWORD` is set to a random 48-character value — see **Using your own database
   name, user or password** below to set these yourself instead.
2. Installs Docker Engine and the Compose plugin, if not already present.
3. Opens ports 22/80/443 in `ufw`, if `ufw` is active.
4. Checks that ports 80/443 are free and that `DOMAIN` resolves to this server.
5. Builds and starts the stack: `docker compose up -d --build -V`.
6. Waits for `https://$DOMAIN` to answer, then prints the next steps.

It is **safe to run again** — existing real values in `.env` are never overwritten.

Then, **first install only**:

1. Open `https://your.domain.example` and create the database. Choose your own **master
   password** and store it safely — Odoo asks for it on every database operation. Do not keep
   the auto-generated one shown on screen.
2. Open `https://your.domain.example/odoo?debug=1`, go to **Apps**, click **Update Apps List**,
   remove the "Apps" filter, search **License API**, click **Activate**.
3. Open the new **Licenses -> License keys** menu and add a key (for example `TEST-1234`).

## Using your own database name, user or password

Before the first run, copy the template and edit it:

```bash
cp .env.example .env
nano .env
```

Set `POSTGRES_DB`, `POSTGRES_USER` and `POSTGRES_PASSWORD` to whatever you want, then run
`bash install.sh your.domain.example` as usual — `install.sh` only fills in values that are
still empty or a placeholder, so your own values are kept as-is.

- Use only letters, digits, `_` and `-`. Spaces, quotes, `<`, `>` and `$` are rejected or will
  break the connection string.
- These values are only read by Postgres **the first time** it creates its data volume. To
  change them after that, either reset the volume (practice data only — see
  **Troubleshooting**) or change the password inside Postgres directly and update `.env` to
  match.

## Configuration: the `.env` file

`.env` is the only place that holds settings and secrets. It is **never committed** (see
`.gitignore`); `.env.example` shows the same variable names with placeholder values.

| Variable | Used by | Meaning |
|---|---|---|
| `POSTGRES_DB` | db | Database name |
| `POSTGRES_USER` | db, odoo | Database user |
| `POSTGRES_PASSWORD` | db, odoo | Database password |
| `DOMAIN` | caddy | Public host name — no `http://`, no trailing slash |

Docker Compose substitutes `${VARIABLE}` in `docker-compose.yaml`; Caddy reads `DOMAIN` as
`{$DOMAIN}` in the `Caddyfile`. To confirm nothing is hard-coded anywhere else:

```bash
grep -rnE "PASSWORD|SECRET" docker-compose.yaml Caddyfile Dockerfile addons/ | grep -v '\${'
```

This should print nothing.

### Adding a new setting

To give the stack a new variable (for example a session secret for a different CRM):

1. Add it to `.env` and to `.env.example` (with a placeholder value in the latter).
2. Reference it in `docker-compose.yaml` as `${YOUR_VARIABLE}` under the right service's
   `environment:`.
3. Add it to the "required variables" check near the top of `install.sh` if it must never be
   left empty.

## Verify the installation (the client's acceptance test)

```bash
curl -I http://your.domain.example          # 1. expect a 308 redirect to https://
docker compose ps                           # 2. caddy, odoo and odoo-db should all be "running"
docker compose exec db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"   # 3. opens a psql prompt
cat .env                                     # 4. every configurable value is here
grep -rnE "PASSWORD|SECRET" docker-compose.yaml Caddyfile Dockerfile addons/ | grep -v '\${' #    (should print nothing — no hard-coded secret)
```

Open `https://your.domain.example` in a browser: the CRM login page loads with a valid padlock.

## License API

| Endpoint | Method | Body | Answer |
|---|---|---|---|
| `/api/health` | GET | none | `{"status": "ok"}` (only once the addon is installed) |
| `/api/license/check` | POST | `{"key": "ABC-123"}` | `{"valid": true, "status": "valid", "expiry_date": "..."}`; other statuses: `expired`, `revoked`, `unknown` |

```bash
curl https://your.domain.example/api/health
curl -X POST https://your.domain.example/api/license/check \
     -H "Content-Type: application/json" -d '{"key":"TEST-1234"}'
```

Keys are managed in the CRM under **Licenses -> License keys** (administrators only).

## Everyday operations

```bash
docker compose logs -f caddy      # certificate / proxy logs
docker compose logs -f odoo       # application logs
docker compose restart odoo
git pull && docker compose up -d --build -V     # deploy a new version
```

Always add `-V` when rebuilding: the Odoo image declares an anonymous volume at
`/mnt/extra-addons`, and without `-V` Compose keeps the old, empty one and hides new addon code.
`-V` never touches your *named* volumes (database, Odoo files, certificates).

**Never run `docker compose down -v`** on a live system — it deletes the database, the CRM's
files and the HTTPS certificate. Plain `docker compose down` is safe and keeps all volumes.

## Backup, redeploy and migrate to a new server

Persistent data lives in three named volumes: `db-data` (PostgreSQL), `odoo-data`
(attachments), `caddy_data` (certificates — re-issued automatically if ever lost).

**Easiest backup (database + files):** open `https://your.domain.example/web/database/manager`,
click **Backup**, enter the master password, and keep the `.zip`.

**Command-line database backup:**

```bash
set -a; . ./.env; set +a
docker compose exec -T db pg_dump -U "$POSTGRES_USER" -Fc YOUR_DATABASE_NAME > crm-db.dump
```

`YOUR_DATABASE_NAME` is the name chosen when the database was created in Odoo (not
`POSTGRES_DB`, unless they happen to match).

**Migrate to a new server:**

1. Create the new server, open ports 22/80/443, and point the domain's A record at its IP.
2. `git clone` the repo onto it and run `bash install.sh your.domain.example`.
3. On the first screen, use **Restore Database** with the backup `.zip`.
4. The restored database already has the License API module installed — confirm with the
   `curl` checks above.
5. Once confirmed, terminate the old server and release any unattached Elastic IP.

## Security notes

- Only Caddy publishes ports (80, 443). Odoo (8069) and PostgreSQL (5432) are reachable only
  inside the Docker network — keep it that way; do not add `ports:` to `odoo` or `db`.
- Set a strong Odoo master password; the database manager page has no other protection.
- `.env` is never committed and is `chmod 600` on the server by `install.sh`.
- `.dockerignore` keeps `.env` out of the built image.
- Restrict port 22 to your own IP in the cloud security group when practical.
- Keep an eye on the cloud provider's billing: a public IPv4 address, running instances and
  attached disks all cost money even when idle. Terminate servers you no longer need.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `install.sh` says port 80/443 is in use | Another web server runs on the host: `sudo systemctl disable --now nginx` |
| Browser shows a certificate error | DNS doesn't point to this server yet, or ports 80/443 are blocked. Check `docker compose logs caddy` |
| `502 Bad Gateway` | Odoo is still starting (wait a minute) or crashed: `docker compose logs odoo` |
| `relation "ir_module_module" does not exist` / Odoo returns 500 on every page | `POSTGRES_DB`/`POSTGRES_USER` in `.env` were still placeholders when Postgres first started. Run `docker compose down`, remove the `db-data` and `odoo-data` volumes (`docker volume ls` to find their names, `docker volume rm` to delete — practice data only), fix `.env`, then rerun `install.sh` |
| `no space left on device` during build | Disk too small; use at least 20 GB, then `docker builder prune -af` |
| "License API" not in the Apps list | Rebuild with `-V`, then **Update Apps List** (developer mode) |
| `/api/health` returns 404 | The License API module isn't installed in this database yet |
| Odoo can't connect to the database after editing `.env` | The existing volume still has the old credentials — see the `ir_module_module` row above |
| SSH "connection timed out" | The network blocks port 22, or the security group has no SSH rule; the instance's public IP also changes after a stop/start |
