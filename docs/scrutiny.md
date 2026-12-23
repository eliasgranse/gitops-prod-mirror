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

2. Create the Secret on the PR branch:

   ```bash
   # switch to the PR branch
   git fetch && git switch scrutiny
   ```

   ```bash
   # paste the Client ID from Forgejo, then press enter
   read -r CLIENT_ID
   ```

   ```bash
   # paste the Client Secret (not shown), then press enter
   read -rs CLIENT_SECRET
   ```

   ```bash
   # write the Secret; the other three values are random
   cat > apps/scrutiny/scrutiny-env.sops.yaml <<END
   apiVersion: v1
   kind: Secret
   metadata:
     name: scrutiny-env
     namespace: scrutiny
   stringData:
     client-id: "$CLIENT_ID"
     client-secret: "$CLIENT_SECRET"
     cookie-secret: "$(openssl rand -hex 16)"
     influxdb-token: "$(openssl rand -hex 32)"
     influxdb-password: "$(openssl rand -hex 16)"
   END
   ```

   ```bash
   # encrypt it before committing
   sops --encrypt --in-place apps/scrutiny/scrutiny-env.sops.yaml
   ```

   ```bash
   # commit and push
   git add apps/scrutiny/scrutiny-env.sops.yaml && git commit -m "feat(scrutiny): add secret" && git push
   ```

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
