# Authentik

Shared login for self-hosted apps. SearXNG will be the first app behind it.

## Database

A role and a database named `authentik` in the CloudNativePG cluster
(`apps/postgres`). Create the Secret **before merging**: `apps/postgres`
already lists the file, so merging without it breaks the whole `postgres`
Kustomization.

On the laptop, in gitops-prod:

```sh
# Switch to the PR branch
git fetch && git switch claude/authentik-db
```

```sh
# Generate a password, and copy it
openssl rand -hex 24
```

```sh
# Opens an editor; the file is encrypted when you save and close
sops apps/postgres/authentik-db.sops.yaml
```

Replace everything with this:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: authentik-db
  namespace: postgres
  labels:
    cnpg.io/reload: "true"
type: kubernetes.io/basic-auth
stringData:
  username: authentik
  password: paste-here
```

```sh
# Commit and push; the file must show only ENC[...] values
git add apps/postgres/authentik-db.sops.yaml && git commit -m "add authentik db secret" && git push
```

After merging, on the server:

```sh
# The authentik database should show APPLIED true
sudo k3s kubectl -n postgres get databases.postgresql.cnpg.io
```

## The server

Chart and settings are in `apps/authentik`. Non-secret settings are in
`config.yaml`, secrets in `authentik-env.sops.yaml`. Create that Secret **before
merging**, or the `authentik` Kustomization fails to build.

First create the mail account `noreply@navra.se` in Stalwart and note its
password. On the laptop, in gitops-prod:

```sh
# Switch to the PR branch
git fetch && git switch claude/authentik-server
```

```sh
# Show the database password you created earlier
sops -d apps/postgres/authentik-db.sops.yaml
```

```sh
# Generate the secret key, and copy it (never change it later)
openssl rand -hex 50
```

```sh
# Opens an editor; the file is encrypted when you save and close
sops apps/authentik/authentik-env.sops.yaml
```

Replace everything with this. The bootstrap values create the admin user
`akadmin` and are only read on the very first start.

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: authentik-env
  namespace: authentik
stringData:
  AUTHENTIK_SECRET_KEY: paste-the-generated-key
  AUTHENTIK_POSTGRESQL__PASSWORD: paste-the-database-password
  AUTHENTIK_EMAIL__PASSWORD: paste-the-mail-password
  AUTHENTIK_BOOTSTRAP_PASSWORD: choose-a-long-admin-password
  AUTHENTIK_BOOTSTRAP_EMAIL: your-email-address
```

```sh
# Commit and push; the file must show only ENC[...] values
git add apps/authentik/authentik-env.sops.yaml && git commit -m "add authentik secrets" && git push
```

After merging, on the server:

```sh
# The first start takes a few minutes; server and worker should become Ready
sudo k3s kubectl -n authentik get pods
```

Authentik is not reachable from outside yet. That is the next change, in
server-mgmt.

## SearXNG

`apps/searxng`, protected by the blueprint in `apps/authentik/blueprints.yaml`.
Members of `authentik Admins` and `vänner` may use it. Create the Secret
**before merging**, on the laptop, in gitops-prod:

```sh
# Switch to the PR branch
git fetch && git switch claude/searxng
```

```sh
# Generate the secret key, and copy it
openssl rand -hex 32
```

```sh
# Opens an editor; the file is encrypted when you save and close
sops apps/searxng/searxng-env.sops.yaml
```

Replace everything with this:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: searxng-env
  namespace: searxng
stringData:
  SEARXNG_SECRET: paste-here
```

```sh
# Commit and push; the file must show only ENC[...] values
git add apps/searxng/searxng-env.sops.yaml && git commit -m "add searxng secret" && git push
```

## Invitations, forgotten passwords and passkeys

`accounts.yaml` in `apps/authentik/blueprints.yaml`. Blueprints are picked up
within an hour. To apply at once, and to see errors, on the server:

```sh
# Apply the account flows now
sudo k3s kubectl -n authentik exec deploy/authentik-worker -- ak apply_blueprint mounted/cm-authentik-blueprints/accounts.yaml
```

```sh
# Check that mail works (put your own address at the end)
sudo k3s kubectl -n authentik exec deploy/authentik-worker -- ak test_email you@example.com
```

To invite someone: Admin interface, Directory, Invitations, Create. Choose the
flow `navra-invitation`, keep it single use, then open the invitation and use
"Send via Email". The new account is put in the group `vänner`.

A passkey is added after sign-up: Settings, MFA Devices, Enroll, WebAuthn device.
