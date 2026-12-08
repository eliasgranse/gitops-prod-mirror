# Anytype (any-sync) on k3s: DRAFT, not registered with Flux

Plan: server-mgmt `docs/anytype-k3s-migration.md`. This directory is **not** reachable by Flux
until `clusters/jonsbo-n5/apps/anytype.yaml` is listed in `clusters/jonsbo-n5/apps/kustomization.yaml`.

Before cutover (needs a human, the live configs hold account keys):

1. Build `anytype-config.sops.yaml` (Secret `anytype-config`) from the live files in
   `/opt/any-sync-dockercompose/etc/`. Keys the Deployment expects:
   `<c>.config.yml` and `<c>.network.yml` for `c` in `coordinator`, `consensusnode`, `filenode`,
   `node-1`, `node-2`, `node-3` (the files from `etc/any-sync-<c>/`; nodes mount at
   `/etc/any-sync-node`), plus `aws-credentials` (from `etc/.aws/credentials`).
   Edits needed in the copies (the pod shares one network namespace):
   - `yamux`/`quic` `listenAddrs`: `0.0.0.0:<port>` instead of compose hostnames
   - unique per-daemon `metric.addr` (default `:8000`) and node `apiServer.listenAddr` (`:8080`)
   - filenode `s3Store.endpoint`: `http://host-rustfs:9000`
   Encrypt with `sops`, delete the plaintext, add the file to `kustomization.yaml`.
2. Mount paths, subPaths and the Redis/Mongo commands follow upstream's compose file
   (any-sync-dockercompose `960805a`). Still verify against the host's compose and `.env`.
3. Check `kubectl kustomize apps/anytype` and a server-side dry run.
4. Cutover and rollback: see the plan. Compose and the pod must never run together.
