#!/usr/bin/env bash
set -euo pipefail

SAMBA_REALM="${SAMBA_REALM:-PULLR.DE}"
SAMBA_DOMAIN="${SAMBA_DOMAIN:-PULLR}"
SAMBA_ADMIN_PASSWORD="${SAMBA_ADMIN_PASSWORD:-}"
SAMBA_DNS_BACKEND="${SAMBA_DNS_BACKEND:-SAMBA_INTERNAL}"
SAMBA_DNS_FORWARDER="${SAMBA_DNS_FORWARDER:-1.1.1.1}"
SAMBA_HOST_IP="${SAMBA_HOST_IP:-}"
SAMBA_INTERFACES="${SAMBA_INTERFACES:-}"
SAMBA_BIND_INTERFACES_ONLY="${SAMBA_BIND_INTERFACES_ONLY:-}"
SAMBA_SERVER_ROLE="${SAMBA_SERVER_ROLE:-dc}"
SAMBA_USE_RFC2307="${SAMBA_USE_RFC2307:-true}"
SAMBA_HOSTNAME="${SAMBA_HOSTNAME:-}"

SAMBADB_MARKER="/var/lib/samba/private/secrets.ldb"

log() { echo "[$(date -Is)] $*"; }

if [[ ! -e "${SAMBADB_MARKER}" ]]; then
  log "Samba AD DC scheint noch nicht provisioniert zu sein. Starte Provisioning…"

  if [[ -z "${SAMBA_ADMIN_PASSWORD}" ]]; then
    log "FEHLER: SAMBA_ADMIN_PASSWORD ist leer. Bitte als Env setzen."
    exit 2
  fi

  rm -f /etc/samba/smb.conf /etc/krb5.conf || true

  PROVISION_ARGS=(
    "domain" "provision"
    "--server-role=${SAMBA_SERVER_ROLE}"
    "--dns-backend=${SAMBA_DNS_BACKEND}"
    "--realm=${SAMBA_REALM}"
    "--domain=${SAMBA_DOMAIN}"
    "--adminpass=${SAMBA_ADMIN_PASSWORD}"
  )

  if [[ "${SAMBA_USE_RFC2307}" == "true" ]]; then
    PROVISION_ARGS+=("--use-rfc2307")
  fi

  # Optionaler Hostname (NetBIOS/short). FQDN wird über Docker-Hostname/Domainname erreicht.
  if [[ -n "${SAMBA_HOSTNAME}" ]]; then
    PROVISION_ARGS+=("--host-name=${SAMBA_HOSTNAME}")
  fi

  if [[ -n "${SAMBA_HOST_IP}" ]]; then
    PROVISION_ARGS+=("--host-ip=${SAMBA_HOST_IP}")
  fi

  samba-tool "${PROVISION_ARGS[@]}"

  if [[ -f /var/lib/samba/private/krb5.conf ]]; then
    cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
  fi

  # Docker-/Container-sinnvolle Defaults: Forwarder + begrenzte RPC-Range (leichter zu publishen).
  if [[ -f /etc/samba/smb.conf ]]; then
    # Entferne ggf. bereits vorhandene Zeilen (können sonst in einer Share-Sektion landen => Warnungen).
    sed -i -E \
      -e '/^[[:space:]]*dns forwarder[[:space:]]*=.*$/Id' \
      -e '/^[[:space:]]*rpc server dynamic port range[[:space:]]*=.*$/Id' \
      -e '/^[[:space:]]*interfaces[[:space:]]*=.*$/Id' \
      -e '/^[[:space:]]*bind interfaces only[[:space:]]*=.*$/Id' \
      /etc/samba/smb.conf

    awk -v dnsbackend="${SAMBA_DNS_BACKEND}" \
        -v fwd="${SAMBA_DNS_FORWARDER}" \
        -v range="49152-49250" \
        -v ifs="${SAMBA_INTERFACES}" \
        -v bio="${SAMBA_BIND_INTERFACES_ONLY}" '
      BEGIN { inserted=0 }
      /^\[global\][[:space:]]*$/ {
        print;
        if (!inserted) {
          print "";
          print "; --- Docker overrides ---";
          if (toupper(dnsbackend) != "NONE") {
            print "; Upstream DNS für die interne Samba-DNS (nicht /etc/resolv.conf)";
            print "dns forwarder = " fwd;
            print "";
          } else {
            print "; Externes DNS: interne Samba-DNS ist deaktiviert";
            print "; Verhindert Aufruf von samba_dnsupdate beim Start";
            print "dns update command = /bin/true";
            print "";
          }
          print "; Dynamische RPC-Ports einschränken (sonst sehr große Range)";
          print "rpc server dynamic port range = " range;
          if (ifs != "") {
            print "";
            print "; Optional: Samba nur an bestimmte Interfaces/IPs binden";
            print "interfaces = " ifs;
          }
          if (bio != "") {
            print "bind interfaces only = " bio;
          }
          inserted=1;
        }
        next
      }
      { print }
      END {
        if (!inserted) {
          print "";
          print "; WARN: [global] section nicht gefunden – keine Docker overrides eingefügt.";
        }
      }
    ' /etc/samba/smb.conf > /etc/samba/smb.conf.new && mv /etc/samba/smb.conf.new /etc/samba/smb.conf
  fi

  log "Provisioning abgeschlossen."
else
  # Falls Container aus einem provisionierten Layer/Import kommt, trotzdem krb5.conf sicherstellen.
  if [[ -f /var/lib/samba/private/krb5.conf && ! -f /etc/krb5.conf ]]; then
    cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
  fi
fi

log "Starte Samba AD DC (foreground)…"
exec samba -i

