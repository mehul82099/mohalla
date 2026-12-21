# How milestone 1 is hosted

Zero spend, on the existing Oracle VM (152.67.0.90), next to the other projects
but with its own database and its own container. Nothing here touches the
RestroControl app or the MobiStock database.

```
internet -> Caddy (rcedge container, :443)
              |-- /                -> RestroControl (unchanged)
              '-- /mohalla-api/*  -> mohalla-api container :8098
                                        |
                                        '-- SQLite at /opt/avatar-data/mohalla/mohalla.db
```

Public base URL: `https://restrocontrol.new.tg/mohalla-api`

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

`/home/ubuntu/restrocontrol-edge/Caddyfile`, inside the `restrocontrol.new.tg`
site block:

```
handle_path /mohalla-api/* {
    reverse_proxy http://mohalla-api:8098
}
```

`handle_path` strips the prefix, so the app sees `/api/health`, not
`/mohalla-api/api/health`. Reload without dropping connections:

```bash
docker exec rcedge caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
docker exec rcedge caddy reload  --config /etc/caddy/Caddyfile --adapter caddyfile
```

## Backups

There are none yet. The database is one SQLite file; copy
`/opt/avatar-data/mohalla/mohalla.db` (plus `-wal`) to back it up. Milestone 1
holds test accounts only.
