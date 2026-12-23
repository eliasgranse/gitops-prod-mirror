# CloudNativePG

Trial setup of phase 7 in the k3s migration plan (server-mgmt). The host
Postgres stays as it is and every app keeps using it.

| Path | What | Deployed when this is merged |
|---|---|---|
| `apps/cnpg` | The operator and the backup plugin | yes |
| `apps/cert-manager` | cert-manager, needed by the plugin | yes |
| `apps/postgres` | One Postgres 18 cluster | no, see below |

## Before you register the database

1. **Storage.** Volumes go on the ZFS dataset `hdd-pool/k3s-storage`
   (server-mgmt `docs/k3s-storage.md`). Check that k3s uses it, because an
   existing volume does not move:

   ```sh
   # Must show /mnt/hdd-pool/k3s-storage
   sudo k3s kubectl -n kube-system get configmap local-path-config -o yaml | grep k3s-storage
   ```

2. **Backup credentials.** Do the two sections below first.

## Bucket and key (on the laptop, in server-mgmt)

The backups go to the bucket `cnpg-backups` in RustFS, with its own key that can
only reach that bucket. Ansible creates both (server-mgmt PR 62, merge it first).

```sh
# Generate the access key, and copy it
openssl rand -hex 10
```

```sh
# Generate the secret key, and copy it
openssl rand -hex 20
```

```sh
# Add vault_cnpg_backup_access_key and vault_cnpg_backup_secret_key
ansible-vault edit group_vars/homeservers/vault.yml
```

```sh
# Commit the encrypted vault
git commit -m "vault: add cnpg backup key" group_vars/homeservers/vault.yml && git push
```

```sh
# Create the bucket and the key (add --check first to preview)
ansible-playbook playbooks/playbook.yaml --tags rustfs --diff
```

## Secret (on the laptop, in gitops-prod)

```sh
# Opens an editor; the file is encrypted when you save and close
sops apps/postgres/backup-s3.sops.yaml
```

Replace everything with this, using the two values from above:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: cnpg-backup-s3
  namespace: postgres
stringData:
  ACCESS_KEY_ID: paste-here
  ACCESS_SECRET_KEY: paste-here
```

Commit the file. It must show only `ENC[...]` values.

## Register the database

Add this line under `resources` in `clusters/jonsbo-n5/apps/kustomization.yaml`,
then merge:

```yaml
  - postgres.yaml
```

## Check

```sh
# The operator is running
sudo k3s kubectl -n cnpg-system get pods
```

```sh
# The cluster reports "Cluster in healthy state" (after registering it)
sudo k3s kubectl -n postgres get clusters.postgresql.cnpg.io
```

## Backups

WAL is archived continuously and a base backup is taken every night, both kept
14 days. They are on the same server as the database. The copy that survives
losing the pool is the `rustfs` dataset on the backup disk (`backup-to-disk`).

```sh
# After registering: the first backup should say "completed"
sudo k3s kubectl -n postgres get backups.postgresql.cnpg.io
```

## Restore test

Do this once before moving an app, on the server, in a clone of gitops-prod
(or paste the file into `sudo k3s kubectl apply -f -`).

```sh
# Put a marker in the real database
sudo k3s kubectl -n postgres exec postgres-1 -c postgres -- psql -d app -c 'create table restore_test as select now() as at'
```

```sh
# Push the current WAL segment to the backup
sudo k3s kubectl -n postgres exec postgres-1 -c postgres -- psql -c 'select pg_switch_wal()'
```

```sh
# Restore into a second cluster, a minute or so later
sudo k3s kubectl apply -f migrations/cnpg-restore-test/cluster.yaml
```

```sh
# Wait until it is ready
sudo k3s kubectl -n postgres wait --for=condition=Ready cluster.postgresql.cnpg.io/postgres-restore --timeout=10m
```

```sh
# The marker must be there
sudo k3s kubectl -n postgres exec postgres-restore-1 -c postgres -- psql -d app -c 'select * from restore_test'
```

```sh
# Remove the test cluster and the marker
sudo k3s kubectl -n postgres delete cluster.postgresql.cnpg.io postgres-restore
sudo k3s kubectl -n postgres exec postgres-1 -c postgres -- psql -d app -c 'drop table restore_test'
```

## Databases for apps

Each app gets a role in `apps/postgres/cluster.yaml`, a `Database` object and a
password Secret. Hinode is first. Create its Secret **before merging**, on the
laptop, on the PR branch:

```sh
# Switch to the branch
git fetch && git switch claude/cnpg-hinode-db
```

```sh
# Generate a password, and copy it
openssl rand -hex 24
```

```sh
# Opens an editor; the file is encrypted when you save and close
sops apps/postgres/hinode-db.sops.yaml
```

Replace everything with this:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: hinode-db
  namespace: postgres
  labels:
    cnpg.io/reload: "true"
type: kubernetes.io/basic-auth
stringData:
  username: hinode
  password: paste-here
```

```sh
# Commit and push; the file must show only ENC[...] values
git add apps/postgres/hinode-db.sops.yaml && git commit -m "add hinode db secret" && git push
```

After merging:

```sh
# APPLIED should be true
sudo k3s kubectl -n postgres get databases.postgresql.cnpg.io
```

## Switching Hinode over

The data is already restored into `hinode`, and Hinode is stopped with its Flux
Kustomization suspended. Only `DATABASE_URL` is left, and it is encrypted.

On the laptop, on the PR branch, before merging:

```sh
# Switch to the branch
git fetch && git switch claude/hinode-cnpg
```

```sh
# Show the password of the new database user
sops -d apps/postgres/hinode-db.sops.yaml
```

```sh
# Change only the DATABASE_URL line, then save and close
sops apps/hinode/hinode-env.sops.yaml
```

```yaml
DATABASE_URL: postgres://hinode:PASSWORD@postgres-rw.postgres:5432/hinode
```

```sh
# Commit and push
git commit -m "hinode: use the CloudNativePG database" apps/hinode/hinode-env.sops.yaml && git push
```

After merging, on the server:

```sh
# Fetch the merge, and check that the revision is the new commit
sudo flux reconcile source git flux-system --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# Apply the new Secret and start Hinode
sudo flux resume kustomization hinode --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# Running, and no database errors in the log
sudo k3s kubectl -n hinode get pods
sudo k3s kubectl -n hinode logs deploy/hinode --tail=30
```

To go back, revert the merge. Anything written after the switch exists only in
the new database.

## Moving an app later

The migration plan starts with SonarQube, because losing it costs little. For
each app: take a fresh dump and a snapshot, restore into the new cluster, point
the app at the service `postgres-rw.postgres`, and keep the old database
untouched. Anything written after the switch exists only in the new database.
