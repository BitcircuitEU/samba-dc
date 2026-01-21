## Samba AD Domain Controller (Debian 12) als Docker Container

Dieses Setup provisioniert den Samba AD DC **beim ersten Container-Start** (nicht beim Image-Build), basierend auf Env-Variablen.

### Wichtige Hinweise

- **Realm/DNS/FQDN müssen zusammenpassen**: Typisch ist \(REALM = DNS-Domain in Großbuchstaben\), z.B. `PULLR.DE` und Host `dc1.pullr.de`.
- Dieses Repo nutzt standardmäßig **Bridge-Mode mit expliziten Port-Mappings** (siehe `docker-compose.yml`).
- **DNS/53 wird absichtlich nicht veröffentlicht** (weil ihr externes DNS verwendet).
- Für späteren **tar-Export** nutze **docker commit + docker save** (siehe unten). `docker export` ist dafür i.d.R. ungeeignet, und Volumes sind in `docker save` nicht enthalten.

### Start (Build + Run)

```bash
cd /root/samba
docker compose up -d --build
docker logs -f samba-dc
```

### Konfiguration (Realm/Domain/Passwort)

Passe in `docker-compose.yml` mindestens diese Variablen an:

- `SAMBA_REALM` (z.B. `PULLR.DE`)
- `SAMBA_DOMAIN` (NetBIOS, z.B. `PULLR`)
- `SAMBA_ADMIN_PASSWORD` (z.B. ein starkes Passwort)
- `SAMBA_DNS_BACKEND`:
  - `NONE` wenn du **externes DNS** nutzt (SRV/A Records manuell gepflegt)
  - `SAMBA_INTERNAL` wenn du die interne Samba-DNS nutzen willst
- `SAMBA_DNS_FORWARDER` (nur relevant bei interner DNS, z.B. `1.1.1.1`)
- `hostname`/`domainname` (z.B. `dc1` / `pullr.de`)

### Externes DNS (ohne DNS-Server im Container)

Wenn du sowieso einen externen DNS-Server verwendest, setze `SAMBA_DNS_BACKEND=NONE` und pflege die Records dort.
Mindestens nötig (je nach Umgebung können weitere erforderlich sein):

- `A` Record: `dc1.pullr.de` → IP des DC
- `SRV` Records:
  - `_ldap._tcp.dc._msdcs.pullr.de` → `0 100 389 dc1.pullr.de.`
  - `_kerberos._udp.pullr.de` → `0 100 88 dc1.pullr.de.`
  - `_kerberos._tcp.pullr.de` → `0 100 88 dc1.pullr.de.`
  - `_kpasswd._udp.pullr.de` → `0 100 464 dc1.pullr.de.`
  - `_kpasswd._tcp.pullr.de` → `0 100 464 dc1.pullr.de.`

Hinweis: In echten AD-Setups kommen typischerweise zusätzliche Site/GC/ForestDnsZones/DomainDnsZones-SRV Records dazu. Wenn du magst, kann ich dir aus deinem laufenden DC eine vollständige Record-Liste dumpen.

### Export für Prod (tar)

Empfohlenes Vorgehen:

1. Container provisionieren lassen und testen
2. Image aus dem laufenden Container erstellen:

```bash
docker commit samba-dc samba-dc:prod
docker save -o samba-dc_prod.tar samba-dc:prod
```

Auf dem Zielsystem:

```bash
docker load -i samba-dc_prod.tar
docker run --name samba-dc --network host --restart unless-stopped -d samba-dc:prod
```

### Optional: Persistenz via Volumes (nicht für tar-Export)

Wenn du statt `commit/save` lieber Volumes nutzt, kannst du die `volumes:`-Sektion in `docker-compose.yml` aktivieren.
Beachte: diese Daten musst du dann **separat** migrieren/backupen.

