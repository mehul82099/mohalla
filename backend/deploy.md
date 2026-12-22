# How milestone 1 is hosted

Zero spend, on the existing Oracle VM (152.67.0.90), in its own container with
its own database, answering on its own hostname. Nothing here touches the
RestroControl app or the MobiStock database.

```
internet -> https://mohalla.cc.cd
              |
              v
            Caddy edge (the rcedge container on the VM, :443)
              |
              v
            mohalla-api container :8098
              |
              v
            SQLite at /opt/avatar-data/mohalla/mohalla.db
```

Public base URL: `https://mohalla.cc.cd` (the API answers at the root, so the
health check is `https://mohalla.cc.cd/api/health`).

The edge container also serves RestroControl on its own hostname. They share
the TLS terminator because only one process can hold port 443 on the host, but
each name has its own certificate and its own upstream, and RestroControl's
domain serves none of Mohalla.

## The name

- `mohalla.cc.cd` is a free subdomain on the DNSHE account, registered
  2026-12-22, one A record: `@` -> `152.67.0.90`.
- It is free for a year (expires 2027-12-22) unless it is made permanent in the
  DNSHE Feature Center. RestroControl's name shows "never expires"; this one
  does not yet.
- The certificate is Let's Encrypt, issued through the TLS-ALPN challenge. Port
  80 on that host belongs to another service, so HTTP-01 stays disabled.

## Deploy

```bash
# from a checkout of this repo, on the VM
cd /opt/mohalla/backend
docker build -t mohalla-api:1 .
docker rm -f mohalla-api
docker run -d --name mohalla-api \
  --network rc-edge-private \
  --restart unless-stopped \
  -v /opt/avatar-data/mohalla:/data \
  mohalla-api:1
```

The container joins the private edge network, so Caddy reaches it by name and
no extra port is opened on the host or in the Oracle security list.

## The edge route

`/home/ubuntu/restrocontrol-edge/Caddyfile` holds one site block per hostname.
The Mohalla block is:

```
mohalla.cc.cd {
    tls {
        issuer acme {
            disable_http_challenge
        }
    }
    encode zstd gzip
    reverse_proxy http://mohalla-api:8098
}
```

Reload without dropping connections:

```bash
sudo docker cp /home/ubuntu/restrocontrol-edge/Caddyfile rcedge:/tmp/Caddyfile.new
sudo docker exec rcedge caddy validate --config /tmp/Caddyfile.new --adapter caddyfile
sudo docker exec rcedge caddy reload  --config /tmp/Caddyfile.new --adapter caddyfile
```

That `docker cp` matters. The Caddyfile is bind-mounted into the container as a
single file, so the container keeps the inode it saw when it started: if the
host file is ever replaced rather than rewritten in place (for example with
`sed -i`), `caddy reload` reads the stale copy and silently keeps the old
config. Validate and reload from a copied path, or restart the container.

## Backups

There are none yet. The database is one SQLite file; copy
`/opt/avatar-data/mohalla/mohalla.db` (plus `-wal`) to back it up. Milestone 1
holds test accounts only.
