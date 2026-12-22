# CloudNativePG

Trial setup of phase 7 in the k3s migration plan (server-mgmt). The host
Postgres stays as it is and every app keeps using it.

| Path | What | Deployed when this is merged |
|---|---|---|
| `apps/cnpg` | The operator (Helm chart) | yes |
| `apps/postgres` | One Postgres 18 cluster | no, see below |

## Before you register the database

1. **Storage.** Volumes go on the ZFS dataset `hdd-pool/k3s-storage`
   (server-mgmt `docs/k3s-storage.md`). Check that k3s uses it, because an
   existing volume does not move:

   ```sh
   # Must show /mnt/hdd-pool/k3s-storage
   sudo k3s kubectl -n kube-system get configmap local-path-config -o yaml | grep k3s-storage
   ```

2. **Backups.** Nothing backs up this cluster. The nightly `pg_dump` job only
   covers the host Postgres. Do not move real data here until backups (to RustFS)
   are in place and one restore has been tested.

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

## Moving an app later

The migration plan starts with SonarQube, because losing it costs little. For
each app: take a fresh dump and a snapshot, restore into the new cluster, point
the app at the service `postgres-rw.postgres`, and keep the old database
untouched. Anything written after the switch exists only in the new database.
