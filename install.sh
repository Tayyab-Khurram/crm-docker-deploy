#!/usr/bin/env bash
#
# install.sh - take a fresh Ubuntu/Debian (x86_64) host from zero to a running CRM stack.
#
# Usage:   bash install.sh [your.domain.example]
#
# Safe to re-run. It will:
#   1. create .env from .env.example if it does not exist (random DB password, asks for DOMAIN)
#   2. install Docker Engine + the Compose plugin if they are missing
#   3. open ports 22/80/443 in ufw, if ufw is active
#   4. check that ports 80/443 are free and that DOMAIN points at this server
#   5. build and start the stack:  docker compose up -d --build -V
#   6. wait until https://DOMAIN answers

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

log()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null 2>&1 || die "Run this script as root, or install sudo first."
  SUDO="sudo"
fi

[ -f docker-compose.yaml ] || die "docker-compose.yaml not found. Run this script from the repository folder."

get_var() { grep -E "^$1=" .env 2>/dev/null | tail -n1 | cut -d= -f2- | tr -d '\r' || true; }
set_var() {
  if grep -qE "^$1=" .env; then
    sed -i "s|^$1=.*|$1=$2|" .env
  else
    printf '%s=%s\n' "$1" "$2" >> .env
  fi
}

# ---------------------------------------------------------------- 1. .env
# A value that is empty or still looks like a template placeholder, e.g. <your_postgres_db_name_here>
is_placeholder() {
  case "$1" in
    ""|*"<"*|*">"*|*your_*|*replace*|*change_me*|*changeme*|*"..."*) return 0 ;;
    *) return 1 ;;
  esac
}

log "Step 1/6: configuration (.env)"
if [ ! -f .env ]; then
  [ -f .env.example ] || die ".env.example is missing, cannot create .env."
  cp .env.example .env
  echo "Created .env from .env.example."
fi

sed -i 's/\r$//' .env   # strip Windows line endings if the file was edited on Windows
if [ -s .env ] && [ -n "$(tail -c1 .env)" ]; then echo >> .env; fi   # make sure the last line ends with a newline

# Fill in anything the template left as a placeholder (safe to re-run: real values are never touched)
for pair in "POSTGRES_DB=postgres" "POSTGRES_USER=odoo"; do
  key="${pair%%=*}"; default="${pair#*=}"
  if is_placeholder "$(get_var "$key")"; then
    set_var "$key" "$default"
    echo "Set $key=$default (the template had no real value)."
  fi
done
if is_placeholder "$(get_var POSTGRES_PASSWORD)"; then
  set_var POSTGRES_PASSWORD "$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  echo "Generated a random database password."
fi

DOMAIN="${1:-$(get_var DOMAIN)}"
if [ -z "$DOMAIN" ] && [ -t 0 ]; then
  read -r -p "Domain for the CRM (for example crm.example.com): " DOMAIN
fi
[ -n "$DOMAIN" ] || die "DOMAIN is not set. Run:  bash install.sh your.domain.example"
case "$DOMAIN" in
  *://*|*/*|*" "*) die "DOMAIN must be a bare host name like crm.example.com (no http://, no slashes)." ;;
esac
set_var DOMAIN "$DOMAIN"
chmod 600 .env

for v in POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD DOMAIN; do
  val="$(get_var "$v")"
  [ -n "$val" ] || die "$v is empty in .env"
  case "$val" in
    *"<"*|*">"*|*" "*|*"'"*|*'"'*) die "$v in .env contains characters that are not allowed (spaces, quotes, < or >)." ;;
  esac
done
echo ".env is complete (domain: $DOMAIN)."

# ---------------------------------------------------------------- 2. Docker
log "Step 2/6: Docker Engine and Compose plugin"
if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  . /etc/os-release
  case "${ID}" in
    ubuntu|debian) ;;
    *) die "Unsupported OS '${ID}'. Install Docker Engine + the Compose plugin manually, then re-run." ;;
  esac
  [ "$(dpkg --print-architecture)" = "amd64" ] || warn "This host is not x86_64 (amd64); some images may not be available."
  CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME}}"
  $SUDO apt-get update -y
  $SUDO apt-get install -y ca-certificates curl gnupg
  $SUDO install -m 0755 -d /etc/apt/keyrings
  $SUDO curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
  $SUDO chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${CODENAME} stable" \
    | $SUDO tee /etc/apt/sources.list.d/docker.list >/dev/null
  $SUDO apt-get update -y
  $SUDO apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
else
  echo "Docker and the Compose plugin are already installed."
fi
$SUDO systemctl enable --now docker >/dev/null 2>&1 || true
if [ "$(id -u)" -ne 0 ]; then
  $SUDO usermod -aG docker "$USER" || true   # takes effect at next login; this script uses sudo meanwhile
fi
DC="$SUDO docker compose"

# ---------------------------------------------------------------- 3. firewall
log "Step 3/6: firewall"
if command -v ufw >/dev/null 2>&1 && $SUDO ufw status | grep -q "Status: active"; then
  for rule in 22/tcp 80/tcp 443/tcp 443/udp; do $SUDO ufw allow "$rule" >/dev/null; done
  echo "ufw: ports 22, 80 and 443 allowed."
else
  echo "ufw is not active. Make sure your cloud firewall / security group allows TCP 22, 80 and 443."
fi

# ---------------------------------------------------------------- 4. pre-flight
log "Step 4/6: pre-flight checks"
if ! $DC ps --status running --services 2>/dev/null | grep -qx caddy; then
  for p in 80 443; do
    if [ -n "$($SUDO ss -H -ltn "sport = :$p" 2>/dev/null)" ]; then
      die "Port $p is already used by another program (often nginx or apache). Free it first, e.g.: sudo systemctl disable --now nginx"
    fi
  done
fi

SERVER_IP="$(curl -fsS --max-time 8 https://checkip.amazonaws.com 2>/dev/null | tr -d '[:space:]' || true)"
DNS_IP="$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk 'NR==1{print $1}' || true)"
if [ -z "$DNS_IP" ]; then
  warn "$DOMAIN does not resolve yet. Create the DNS A record pointing to ${SERVER_IP:-this server}; Let's Encrypt cannot issue a certificate until it does."
elif [ -n "$SERVER_IP" ] && [ "$DNS_IP" != "$SERVER_IP" ]; then
  warn "$DOMAIN points to $DNS_IP but this server's public IP is $SERVER_IP. Fix the DNS record or HTTPS will not work."
else
  echo "DNS OK: $DOMAIN -> $DNS_IP"
fi

# ---------------------------------------------------------------- 5. start
log "Step 5/6: build and start the stack (the first build can take several minutes)"
$DC up -d --build -V

# ---------------------------------------------------------------- 6. wait
log "Step 6/6: waiting for https://$DOMAIN (certificate + Odoo start-up)"
ok=0
for _ in $(seq 1 36); do
  if curl -fsS --max-time 5 -o /dev/null "https://$DOMAIN/web/login" 2>/dev/null; then ok=1; break; fi
  sleep 5
done

echo
$DC ps
echo
if [ "$ok" -eq 1 ]; then
  printf '\033[1;32mDone.\033[0m The CRM is live at https://%s\n' "$DOMAIN"
  cat <<NEXT

Next steps (first install only):
  1. Open https://$DOMAIN and create the database. Choose your OWN master password and store it safely.
  2. Open https://$DOMAIN/odoo?debug=1 -> Apps -> Update Apps List -> install "License API".
  3. Check:  curl https://$DOMAIN/api/health
NEXT
else
  warn "The stack is running but https://$DOMAIN is not answering yet."
  echo "Look at:  $DC logs caddy   (certificate problems, usually DNS or ports 80/443)"
  echo "     and: $DC logs odoo    (application errors)"
  echo "If you changed POSTGRES_* in .env after the first start, the old database volume still holds the old values."
  echo "Remove the database volumes, then run this script again:"
  echo "  $DC down"
  echo "  $SUDO docker volume ls            # note the names ending in _db-data and _odoo-data"
  echo "  $SUDO docker volume rm <those two names>"
  exit 1
fi