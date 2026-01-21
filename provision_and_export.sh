#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./provision_and_export.sh --realm REALM --domain NETBIOS --hostname DC1 --dns-domain example.com --admin-pass 'Secret123!' \
    [--dns-backend NONE] [--host-ip 1.2.3.4] [--builder-tag samba-dc:builder] [--tag samba-dc:prod] [--out ./samba-dc_prod.tar] [--timeout 900]

Beispiel (externes DNS, kein DNS/53 im Container):
  ./provision_and_export.sh --realm PULLR.DE --domain PULLR --hostname dc1 --dns-domain pullr.de --admin-pass 'Kennwort1' \
    --dns-backend NONE --tag samba-dc:pullr-prod --out ./samba-dc_pullr-prod.tar

Hinweise:
  - Das Script baut zuerst ein "Builder"-Image aus dem aktuellen Dockerfile.
  - Danach wird ein temporärer Container gestartet, der beim ersten Start provisioniert.
  - Anschließend wird der Container per docker commit in ein finales Image eingefroren und als tar exportiert (docker save).
EOF
}

log() { echo "[$(date -Is)] $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

REALM=""
DOMAIN=""
HOSTNAME=""
DNS_DOMAIN=""
ADMIN_PASS=""
DNS_BACKEND="NONE"
HOST_IP=""
BUILDER_TAG="samba-dc:builder"
FINAL_TAG="samba-dc:prod"
OUT_TAR=""
TIMEOUT_SECS="900"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --realm) REALM="${2:-}"; shift 2;;
    --domain) DOMAIN="${2:-}"; shift 2;;
    --hostname) HOSTNAME="${2:-}"; shift 2;;
    --dns-domain) DNS_DOMAIN="${2:-}"; shift 2;;
    --admin-pass) ADMIN_PASS="${2:-}"; shift 2;;
    --dns-backend) DNS_BACKEND="${2:-}"; shift 2;;
    --host-ip) HOST_IP="${2:-}"; shift 2;;
    --builder-tag) BUILDER_TAG="${2:-}"; shift 2;;
    --tag) FINAL_TAG="${2:-}"; shift 2;;
    --out) OUT_TAR="${2:-}"; shift 2;;
    --timeout) TIMEOUT_SECS="${2:-}"; shift 2;;
    -h|--help) usage; exit 0;;
    *) die "Unbekannter Parameter: $1 (nutze --help)";;
  esac
done

[[ -n "$REALM" ]] || die "--realm ist erforderlich"
[[ -n "$DOMAIN" ]] || die "--domain ist erforderlich"
[[ -n "$HOSTNAME" ]] || die "--hostname ist erforderlich"
[[ -n "$DNS_DOMAIN" ]] || die "--dns-domain ist erforderlich"
[[ -n "$ADMIN_PASS" ]] || die "--admin-pass ist erforderlich"

if [[ -z "${OUT_TAR}" ]]; then
  safe_realm="$(echo "$REALM" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9._-' '_')"
  safe_host="$(echo "$HOSTNAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9._-' '_')"
  OUT_TAR="./samba-dc_${safe_host}_${safe_realm}.tar"
fi

command -v docker >/dev/null 2>&1 || die "docker ist nicht installiert/gefunden"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

TMP_NAME="samba-dc-provision-$(date +%s)"

cleanup() {
  set +e
  docker rm -f "$TMP_NAME" >/dev/null 2>&1
}
trap cleanup EXIT

log "Baue Builder-Image aus aktuellem Dockerfile: ${BUILDER_TAG}"
docker build -t "${BUILDER_TAG}" .

log "Starte Provisioning-Container: ${TMP_NAME}"
RUN_ARGS=(
  run -d
  --name "${TMP_NAME}"
  --hostname "${HOSTNAME}"
  --domainname "${DNS_DOMAIN}"
  -e "SAMBA_REALM=${REALM}"
  -e "SAMBA_DOMAIN=${DOMAIN}"
  -e "SAMBA_ADMIN_PASSWORD=${ADMIN_PASS}"
  -e "SAMBA_DNS_BACKEND=${DNS_BACKEND}"
  -e "SAMBA_HOSTNAME=${HOSTNAME}"
)

if [[ -n "${HOST_IP}" ]]; then
  RUN_ARGS+=(-e "SAMBA_HOST_IP=${HOST_IP}")
fi

RUN_ARGS+=("${BUILDER_TAG}")

docker "${RUN_ARGS[@]}" >/dev/null

log "Warte auf Provisioning (timeout ${TIMEOUT_SECS}s)…"
start_ts="$(date +%s)"
while true; do
  if ! docker ps --format '{{.Names}}' | grep -qx "${TMP_NAME}"; then
    log "Container ist nicht mehr running. Letzte Logs:"
    docker logs --tail 200 "${TMP_NAME}" || true
    die "Provisioning-Container ist vorzeitig beendet"
  fi

  if docker logs "${TMP_NAME}" 2>&1 | grep -q "Provisioning abgeschlossen"; then
    break
  fi

  now_ts="$(date +%s)"
  if (( now_ts - start_ts > TIMEOUT_SECS )); then
    docker logs --tail 200 "${TMP_NAME}" || true
    die "Timeout: Provisioning hat zu lange gedauert"
  fi
  sleep 2
done

log "Provisioning fertig. Freeze Image via docker commit: ${FINAL_TAG}"
docker commit "${TMP_NAME}" "${FINAL_TAG}" >/dev/null

log "Exportiere Image als tar: ${OUT_TAR}"
mkdir -p "$(dirname "${OUT_TAR}")"
docker save -o "${OUT_TAR}" "${FINAL_TAG}"

log "Fertig."
log "Image: ${FINAL_TAG}"
log "Tar:   ${OUT_TAR}"
log "Import auf Zielsystem: docker load -i ${OUT_TAR}"

