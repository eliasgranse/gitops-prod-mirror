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

## Bucket and key (on the server)

The backups go to the bucket `cnpg-backups` in RustFS, with its own key that can
only reach that bucket.

```sh
# Log in to RustFS; it asks for the root access key and secret (in the Ansible vault)
mc alias set rustfs http://localhost:9000
```

```sh
# Create the bucket
mc mb rustfs/cnpg-backups
```

```sh
# Write a policy that allows only this bucket
echo '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:ListBucket","s3:GetBucketLocation","s3:ListBucketMultipartUploads","s3:GetObject","s3:PutObject","s3:DeleteObject","s3:ListMultipartUploadParts","s3:AbortMultipartUpload"],"Resource":["arn:aws:s3:::cnpg-backups","arn:aws:s3:::cnpg-backups/*"]}]}' > /tmp/cnpg-policy.json
```

```sh
# Create the key (put the root access key at the end); copy the two values it prints
mc admin user svcacct add --policy /tmp/cnpg-policy.json rustfs ROOT_ACCESS_KEY
```

```sh
# Forget the root login
mc alias remove rustfs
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

## Moving an app later

The migration plan starts with SonarQube, because losing it costs little. For
each app: take a fresh dump and a snapshot, restore into the new cluster, point
the app at the service `postgres-rw.postgres`, and keep the old database
untouched. Anything written after the switch exists only in the new database.
