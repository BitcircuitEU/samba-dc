FROM debian:12

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    samba \
    smbclient \
    winbind \
    krb5-user \
    krb5-config \
    samba-ad-provision \
    samba-dsdb-modules \
    samba-vfs-modules \
    ca-certificates \
    tini \
  && rm -rf /var/lib/apt/lists/*

# Provisioning/Runtime
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

# AD/DC ports (bridged mode). DNS/53 wird absichtlich nicht exposed.
EXPOSE 88/tcp 88/udp \
  135/tcp \
  137/udp 138/udp \
  139/tcp 445/tcp \
  389/tcp 389/udp \
  636/tcp \
  464/tcp 464/udp \
  3268/tcp 3269/tcp \
  49152-49250/tcp

ENTRYPOINT ["/usr/bin/tini","--","/usr/local/bin/entrypoint.sh"]
