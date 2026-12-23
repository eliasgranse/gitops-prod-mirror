# Scrutiny (disk SMART monitoring)

https://scrutiny.internal.navra.se, LAN only, login with Forgejo.

Traffic: Caddy -> Traefik -> oauth2-proxy -> scrutiny-web. The collector pod reads
the disks and uploads once at start and then daily at 03:00 UTC. No alerts are set up.

## Before merging

1. Create the OAuth2 app and the Secret (needs `sops` and push access; nothing to paste):

   ```bash
   # get the PR branch
   git fetch && git switch scrutiny && git pull
   ```

   ```bash
   # asks for your Forgejo login, creates the app, encrypts, commits and pushes
   bash scripts/secret.sh
   ```

2. Add a UniFi local DNS record `scrutiny.internal.navra.se` -> `192.168.5.17`.
   Caddy gets the certificate with tls-alpn-01, so the name also has to resolve
   publicly to the WAN IP.

## After merging

Merge the server-mgmt PR with the Caddy site and run Ansible.

```bash
# all four pods should become Running
kubectl -n scrutiny get pods
```

```bash
# the collector should list every disk
kubectl -n scrutiny logs deploy/scrutiny-collector
```
