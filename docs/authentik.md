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
