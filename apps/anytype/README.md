# Anytype (any-sync) on k3s: DRAFT, not registered with Flux

Plan: server-mgmt `docs/anytype-k3s-migration.md`. This directory is **not** reachable by Flux
until `clusters/jonsbo-n5/apps/anytype.yaml` is listed in `clusters/jonsbo-n5/apps/kustomization.yaml`.

Before cutover (needs a human, the live configs hold account keys):

1. Build `anytype-config.sops.yaml` (Secret `anytype-config`) from `/opt/any-sync-dockercompose/etc/*`,
   with the edits from the plan: listen addresses `0.0.0.0:<port>`, unique per-daemon metrics/API
   ports (the pod shares one network namespace), filenode S3 endpoint `http://host-rustfs:9000`.
   Encrypt with `sops`, delete the plaintext, add it to `kustomization.yaml`.
2. Mount the config files at the paths each image expects. The current mounts use
   `/etc/any-sync-<component>`; verify them against the host's compose file and fix the
   container `args`/paths. The state `subPath`s (`mongo`, `redis`, `storage/any-sync-node-N`)
   are assumed: check them against `/var/lib/anytype`.
3. Check `kubectl kustomize apps/anytype` and a server-side dry run.
4. Cutover and rollback: see the plan. Compose and the pod must never run together.
