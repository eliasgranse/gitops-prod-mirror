# Stalwart 0.16.27 -> 1.2.4 migration (executed 2026-12-07; kept as record and rollback reference)

Not reconciled by Flux: `migrations/` is outside every Flux Kustomization path
(`./apps/stalwart`, `./apps/hinode`, `clusters/jonsbo-n5`) and outside Renovate's
`apps/` patterns. Everything here is applied by hand. Background and verified facts:
`ansible_home/docs/stalwart-v1-upgrade.md`.

| File | What |
|---|---|
| `configmap.yaml` | `stalwart-migrate-config`: `source.json` (DB `stalwart`) and `target.json` (DB `stalwart_v1`). No secrets. |
| `pod.yaml` | Toolbox Pod `stalwart-migrate` (image `stalwart-migrate:1.1.0`, pinned by digest). Sleeps; every command is a `kubectl exec`. |
| `stalwart-1.2.4.patch` | The change to `apps/stalwart/` for the 1.2.4 cut-over (`git apply --check` passes). NOT applied. |

Secrets: none created. The DB password comes from the existing SOPS Secret `stalwart-env`
(key `STALWART_DB_PASSWORD`, same role for both databases). The blob store (RustFS) keys
and the Brevo login live in the 0.16 database settings and are copied by the migrator.

Why a Pod and not a Job: `prepare` needs a terminal. State dir is an `emptyDir`: fine
because everything runs in this one pod, but it dies with the pod, so copy it out (step 12).

Shorthand used below (run from the Mac):

```sh
k()  { ssh navra.se-ansible "sudo k3s kubectl $(printf '%q ' "$@")"; }      # non-interactive
kt() { ssh -t navra.se-ansible "sudo k3s kubectl $(printf '%q ' "$@")"; }   # with a terminal
M=stalwart-migrate                                                          # the tool inside the pod
ARGS='--source /etc/stalwart-migrate-config/source.json --target /etc/stalwart-migrate-config/target.json --state /var/lib/stalwart-migrate'
```

## A. Preparation (no downtime)

1. **Host DB and pg_hba** (Ansible, already drafted in `ansible_home`): review, then apply.
   ```sh
   cd ~/Git/ansible_home
   ansible-playbook playbooks/playbook.yaml --tags postgresql --check --diff   # expect exactly 2 changed
   ansible-playbook playbooks/playbook.yaml --tags postgresql
   ssh navra.se-ansible "sudo -u postgres psql -lAt | grep '^stalwart'"          # stalwart and stalwart_v1
   ```
2. **Fresh backup of the 0.16 DB** (the migrator never writes to it, but this is the rollback anchor):
   ```sh
   ssh navra.se-ansible 'D=/var/tmp/stalwart-pre-v1-$(date +%Y%m%d); sudo install -d -m 0700 -o postgres $D && sudo -u postgres pg_dump -Fc stalwart -f $D/stalwart.dump && sudo ls -l $D'
   ```
3. **Start the toolbox pod.**
   ```sh
   k apply -f - < migrations/stalwart-v1/configmap.yaml
   k apply -f - < migrations/stalwart-v1/pod.yaml
   k -n stalwart wait --for=condition=Ready pod/stalwart-migrate --timeout=180s
   k -n stalwart exec stalwart-migrate -- $M --version
   ```
4. **Prepare** (interactive; 0.16 keeps running). Expected answers: reuse the external blob
   store (bucket `stalwart-blobs`, same keys: the bucket is empty and dedicated, nothing is copied);
   keep all data categories. Then read the plan.
   ```sh
   kt -n stalwart exec -it stalwart-migrate -- $M prepare --source /etc/stalwart-migrate-config/source.json --state /var/lib/stalwart-migrate   # prepare takes no --target
   k -n stalwart exec stalwart-migrate -- cat /var/lib/stalwart-migrate/prepare-report.txt     # no secrets expected; skim for 'dropped' rows
   ```
   Check in the report: the Brevo relay route (should become `Basic` auth), the ACME provider
   (`changed`, not `dropped`), DKIM signatures, listeners, the S3 blob store, the Redis in-memory store.
5. **Rehearsal copy** with 0.16 still serving (writes only into `stalwart_v1`):
   ```sh
   k -n stalwart exec stalwart-migrate -- $M run $ARGS
   k -n stalwart exec stalwart-migrate -- $M status --state /var/lib/stalwart-migrate
   k -n stalwart exec stalwart-migrate -- $M report --state /var/lib/stalwart-migrate --severity error
   ```
   Expected `error` rows: the ~8 test mails whose bodies sit in the Postgres blob table (3 blobs) but not in the
   (empty) S3 bucket. They block `run --final` unless you decide to accept them (`--allow-errors`, step 8).
   If the rehearsal shows a problem that needs a different answer, reset: delete state
   (`exec ... rm -rf /var/lib/stalwart-migrate/*`), `DROP DATABASE stalwart_v1; CREATE DATABASE stalwart_v1 OWNER stalwart;`
   (as `postgres`), re-run `prepare`.

## B. Cut-over (downtime starts at step 6; expect 10-15 minutes)

6. **Stop 0.16** (suspend Flux first, or it scales the Deployment back up within 10 minutes):
   ```sh
   k -n flux-system patch kustomization stalwart --type merge -p '{"spec":{"suspend":true}}'
   k -n stalwart scale deploy/stalwart --replicas=0
   k -n stalwart wait --for=delete pod -l app=stalwart --timeout=90s
   ```
7. **Final copy** (waits 30 s to see that 0.16 is idle, asks for `yes`). `--include queue,tasks` hands over any
   queued outbound mail and scheduled tasks (spam model: bucket has none, nothing to overwrite).
   ```sh
   kt -n stalwart exec -it stalwart-migrate -- $M run --final --include queue,tasks $ARGS
   ```
8. If (and only if) the only blocking rows are the missing-blob test mails and you accept losing them, repeat step 7
   with `--allow-errors` added.
9. **Verify** and keep the reports:
   ```sh
   k -n stalwart exec stalwart-migrate -- $M verify --full $ARGS
   k -n stalwart exec stalwart-migrate -- $M status --state /var/lib/stalwart-migrate      # final run: done, 0 accounts in error
   k -n stalwart exec stalwart-migrate -- $M report --state /var/lib/stalwart-migrate --severity error
   k -n stalwart exec stalwart-migrate -- cat /var/lib/stalwart-migrate/final-report.txt
   ```
10. **Deploy 1.2.4 through GitOps.** In `gitops-prod`: `git apply migrations/stalwart-v1/stalwart-1.2.4.patch`
    (new image `v1.2.4@sha256:df7bab39...`, config DB `stalwart_v1`, one-restart `STALWART_UPDATE_ROLE_PERMISSIONS`,
    longer startupProbe), commit, push, then:
    ```sh
    k -n flux-system patch kustomization stalwart --type merge -p '{"spec":{"suspend":false}}'
    k -n flux-system annotate gitrepository/flux-system reconcile.fluxcd.io/requestedAt="$(date +%s)" --overwrite
    k -n flux-system annotate kustomization/stalwart reconcile.fluxcd.io/requestedAt="$(date +%s)" --overwrite
    k -n stalwart rollout status deploy/stalwart --timeout=300s
    k -n stalwart logs deploy/stalwart -c stalwart --tail=80       # five mail listeners + HTTP 8009, no store error
    ```
    First start needs outbound HTTPS to GitHub (WebUI 2.x bundle, spam rules); without it `/admin` returns 404.
11. **Post checks** (see the runbook for the full list): admin login at `stalwart.navra.se/admin` (LAN);
    Settings: blob store S3 `host-rustfs:9000`, In-Memory Store = Redis `127.0.0.1:6380`, outbound route `brevo`,
    ACME provider + the `*.navra.se` certificate, DKIM selectors per domain (and that nothing rotated or
    republished DNS), hostname; send a test mail via Hinode; inbound on port 25 from outside; 465/993 certificate.
    Then remove `STALWART_UPDATE_ROLE_PERMISSIONS` (second commit).
12. **Keep the state, then clean up.** `rollback` needs the migrator state dir, so copy it out before deleting the pod
    (it can hold secrets: 0700, never in git):
    ```sh
    ssh navra.se-ansible 'sudo install -d -m 0700 /var/tmp/stalwart-migrate-state'
    k -n stalwart exec stalwart-migrate -- tar -C /var/lib/stalwart-migrate -cf - . | ssh navra.se-ansible 'sudo tar -C /var/tmp/stalwart-migrate-state -xf -'
    k -n stalwart delete pod stalwart-migrate && k -n stalwart delete cm stalwart-migrate-config
    ```
    Keep DB `stalwart` and the dump for at least two weeks; add `stalwart_v1` to `backup_postgres_databases` in
    `ansible_home` (and drop `stalwart` from it later).

## Rollback

- Before 1.x has accepted mail: suspend Flux, `git revert` the cut-over commit (or scale 1.x to 0 and re-pin
  `v0.16.27@sha256:c429b311...` with database `stalwart`), resume Flux. The 0.16 DB and the (empty) bucket are untouched.
  Caveat: once 1.x has run on the shared bucket the 0.16 store is no longer a safe fallback in general (1.x deletes
  unreferenced blobs, writes spam-model keys); with this empty bucket the exposure is small.
- After 1.x has served users: `stalwart-migrate rollback --source <1.x config> --target <new empty 0.16 config>
  --state <new dir> --forward-state <saved state dir>` into a NEW empty 0.16 database (page:
  https://stalw.art/docs/install/upgrade/from-0-16/rollback/). Drain the 1.x queue first.
