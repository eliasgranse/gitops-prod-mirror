# Scrutiny (disk SMART monitoring)

https://scrutiny.internal.navra.se, LAN only, login with Forgejo.

Traffic: Caddy -> Traefik -> oauth2-proxy -> scrutiny-web. The collector pod reads
the disks and uploads once at start and then daily at 03:00 UTC. No alerts are set up.

## Before merging

1. Create an OAuth2 application in Forgejo
   (https://forgejo.internal.navra.se/user/settings/applications):

   - Name: `scrutiny`
   - Redirect URI: `https://scrutiny.internal.navra.se/oauth2/callback`
   - Confidential client: yes

2. Create `apps/scrutiny/scrutiny-env.sops.yaml` by hand on the PR branch: a Secret
   `scrutiny-env` in namespace `scrutiny` with these `stringData` keys, then encrypt it
   with `sops --encrypt --in-place`.

   | Key | Value |
   | --- | --- |
   | `client-id`, `client-secret` | from the Forgejo application |
   | `cookie-secret` | `openssl rand -hex 16` |
   | `influxdb-token` | `openssl rand -hex 32` |
   | `influxdb-password` | `openssl rand -hex 16` |

3. Add a UniFi local DNS record `scrutiny.internal.navra.se` -> `192.168.5.17`.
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
