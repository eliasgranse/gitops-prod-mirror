# Flux Operator migration (bootstrapped Flux -> FluxInstance + web UI)

Status: PLAN, nothing applied. Written 2026-12-06 for the single-node k3s on
jonsbo_n5. Replaces the hand-applied `gotk-components.yaml` + `gotk-sync.yaml`
with the Flux Operator, which gives the embedded web UI. Flux stays v2.10.x.

All cluster commands go over ssh (`ssh navra.se-ansible 'sudo k3s kubectl ...'`).
Run the steps one at a time and check the output before the next.

## Target state

- `flux-operator` Deployment (pinned release asset `v0.64.0`, committed as
  `clusters/jonsbo-n5/flux-system/flux-operator/install.yaml`, checksum in its
  README) plus the 4 operator CRDs, in `flux-system`.
- `FluxInstance/flux` (`flux-instance.yaml`): Flux 2.10.x, only source,
  kustomize and helm controllers, sync from the GitHub mirror with Secret
  `flux-system`, path `./clusters/jonsbo-n5`, SOPS via `sops-age`.
- Web UI: on, port 9080, ClusterIP Service, reached only by port-forward.
- Both Secrets stay as they are, nothing in them changes.
- Git no longer contains `gotk-components.yaml` / `gotk-sync.yaml`.

## Web UI: auth and what a user can do

With no web config (our setup, and the operator default) there is NO
authentication. Per the docs the UI then runs as the operator's own service
account and is read-only: it shows Flux resources, their status, and workloads,
but not the data of Secrets or ConfigMaps. All actions (reconcile, suspend,
resume, restart, delete pod, download artifact, pod logs) are disabled unless
authentication is configured.

What that means here:

- The operator service account is cluster-admin. A bug in the UI would run with
  that power; the docs describe a past impersonation-bypass advisory
  (GHSA-4xh5-jcj2-ch8q, fixed in v0.40.0, we install v0.64.0).
- Who can reach 9080: nobody on the LAN (ClusterIP, 10.43.0.0/16 is not routed).
  Pods in other namespaces cannot (the Flux `allow-egress` NetworkPolicy only
  admits pods of `flux-system`). Processes on the host can reach the ClusterIP,
  and anyone with ssh + sudo is cluster-admin anyway.
- Do NOT bind the role `flux-web-user` to the anonymous identity as a
  shortcut: it grants get/list/watch on `*/*`, which includes Secrets. If the UI
  is ever exposed beyond port-forward, use SSO (OIDC: Dex/Keycloak) with
  groups bound to `flux-web-user` / `flux-web-admin`.
- Not verified by us until step 11: that actions are really absent without auth.

## Why these choices

- Rendered manifest from the GitHub release instead of Helm: no `helm` on the
  host, the diff of an upgrade is reviewable in Git, the asset has a SHA-256
  digest published by GitHub. The chart would allow web settings through
  values; we have none, so the manifest is enough. If SSO is added later,
  switch to the chart (`HelmRelease`) or add a `web-config` Secret by hand.
- `install.yaml` includes the `flux-system` Namespace. It is removed by a
  kustomize patch: the namespace holds the Secrets and must never be part of a
  Flux inventory (pruning it would delete them).
- Flux manages the operator and the FluxInstance from Git afterwards. The
  FluxInstance in turn manages the Flux objects that sync it. That loop is the
  documented pattern, with one rule: never delete the FluxInstance (the
  operator then uninstalls the Flux controllers).

## Why the order matters: how Flux could delete itself

The current root Kustomization `flux-system` has `prune: true` and its
inventory contains: the Namespace, the 8 Flux CRDs, ClusterRoles/Bindings, the
3 controller Deployments, NetworkPolicies, ResourceQuota, and the GitRepository
and Kustomization themselves. The moment `gotk-components.yaml` leaves Git, a
normal run would garbage-collect all of that: CRDs go (and with them every Flux
object), the namespace goes (and with it the Secrets). So:

1. every object in that inventory gets the annotation
   `kustomize.toolkit.fluxcd.io/prune: disabled` BEFORE Git changes (Flux skips
   such objects during garbage collection);
2. the old Kustomization is suspended while the operator takes over, so the two
   do not fight over the same Deployments;
3. Git is changed only after the operator has taken over, and the Kustomization
   is resumed only after the new revision is fetched and the annotations are
   verified.

## Cutover

Preconditions: cluster healthy (`flux-system` Kustomization Ready), the age key
and the deploy key are recoverable (password manager / Ansible vault / GitHub
mirror allows a new deploy key), `gitops-prod` working tree on `main` equal to
the mirror, kustomize on the Mac.

### 1. Baseline

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get gitrepository,kustomization,deploy,secret'
```

### 2. Mark the rollback point in Git

```bash
git -C ~/Git/gitops-prod tag pre-flux-operator d79732c
```

(`d79732c` is the commit at the time of writing. Check `git log -1` first; use
the then-current `main`. Push the tag to Forgejo only, not needed on GitHub.)

### 3. Back up the two Secrets on the host (root-only, removed in step 12)

```bash
ssh navra.se-ansible 'sudo sh -c "umask 077; mkdir -p /root/flux-backup && k3s kubectl -n flux-system get secret flux-system sops-age -o yaml > /root/flux-backup/secrets.yaml && ls -l /root/flux-backup"'
```

### 4. Protect everything in the old inventory from pruning

Dry run first (server-side, changes nothing); all 26 entries must resolve:

```bash
ssh navra.se-ansible 'bash -s' <<'EOF'
set -eu
K="sudo k3s kubectl"
$K -n flux-system get kustomization flux-system -o jsonpath='{range .status.inventory.entries[*]}{.id}{"\n"}{end}' |
while IFS=_ read -r ns name group kind; do
  res="$kind"; [ -n "$group" ] && res="$kind.$group"
  if [ -n "$ns" ]; then $K -n "$ns" annotate "$res" "$name" kustomize.toolkit.fluxcd.io/prune=disabled --overwrite --dry-run=server
  else $K annotate "$res" "$name" kustomize.toolkit.fluxcd.io/prune=disabled --overwrite --dry-run=server; fi
done
EOF
```

Real run: same block without `--dry-run=server`. Then check that none is
missing the annotation (expect 26 objects before, then no object lines after;
a stray "No resources found" notice is noise):

```bash
ssh navra.se-ansible 'sudo k3s kubectl get ns,crd,clusterrole,clusterrolebinding,sa,svc,deploy,netpol,resourcequota,gitrepository,kustomization -A -l kustomize.toolkit.fluxcd.io/name=flux-system -o custom-columns=KIND:.kind,NAME:.metadata.name,PRUNE:".metadata.annotations.kustomize\.toolkit\.fluxcd\.io/prune" --no-headers | grep -v disabled'
```

### 5. Suspend the old root Kustomization

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system patch kustomization flux-system --type merge -p "{\"spec\":{\"suspend\":true}}"'
```

### 6. Install the operator (CRDs + Deployment only)

Run from a checkout of `gitops-prod` that contains the new files (not yet
committed or pushed):

```bash
kustomize build clusters/jonsbo-n5/flux-system/flux-operator | ssh navra.se-ansible 'sudo k3s kubectl apply --server-side -f -'
```

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system rollout status deploy/flux-operator --timeout=120s'
```

Field manager is the default `kubectl`, which Flux's kustomize-controller
migrates to itself on its first apply of these objects (step 11).

### 7. Create the FluxInstance (the actual takeover)

```bash
ssh navra.se-ansible 'sudo k3s kubectl apply -f -' < clusters/jonsbo-n5/flux-system/flux-instance.yaml
```

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system wait fluxinstance/flux --for=condition=Ready --timeout=300s'
```

Expect: the three controllers are replaced (brief restart), `GitRepository` and
`Kustomization` `flux-system` are rewritten by the operator.

### 8. Verify the takeover (the Kustomization is still suspended)

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get fluxinstance,deploy,gitrepository,kustomization'
```

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get kustomization flux-system -o jsonpath="{.spec.decryption}{\"\n\"}{.spec.path}{\"\n\"}{.spec.suspend}{\"\n\"}"'
```

Expect `decryption` = sops/`sops-age`, path `./clusters/jonsbo-n5`, suspend
still `true`. Both Secrets still exist (`get secret flux-system sops-age`).
Re-run the check from step 4: all objects must still carry `prune: disabled`
(if the operator dropped it, STOP and re-annotate before going on).

### 9. Change Git

In `gitops-prod`: add `flux-system/flux-operator/`, `flux-system/flux-instance.yaml`,
the new `flux-system/kustomization.yaml` and `docs/flux-operator-migration.md`;
delete `flux-system/gotk-components.yaml` and `flux-system/gotk-sync.yaml`.
One commit, push to Forgejo, let the mirror push to GitHub. Then wait until the
source has the new revision (the suspended Kustomization does not apply it yet):

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get gitrepository flux-system -o jsonpath="{.status.artifact.revision}{\"\n\"}"'
```

It must equal the new commit hash on GitHub. Force it with
`kubectl -n flux-system annotate gitrepository flux-system reconcile.fluxcd.io/requestedAt="$(date +%s)" --overwrite`.

### 10. Resume the Kustomization

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system patch kustomization flux-system --type merge -p "{\"spec\":{\"suspend\":null}}"'
```

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system wait kustomization/flux-system --for=condition=Ready --timeout=180s'
```

### 11. Verify the end state

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get kustomization flux-system -o jsonpath="{range .status.inventory.entries[*]}{.id}{\"\n\"}{end}"'
```

Expect only the operator objects (4 CRDs, ClusterRoles/Binding, SA, Service,
Deployment) and the FluxInstance. The controllers, CRDs, Secrets and
namespace must all still exist:

```bash
ssh navra.se-ansible 'sudo k3s kubectl get crd | grep -c fluxcd; sudo k3s kubectl -n flux-system get deploy,secret,netpol'
```

Take ownership check (kustomize-controller owns the operator Deployment now):

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get deploy flux-operator --show-managed-fields -o jsonpath="{range .metadata.managedFields[*]}{.manager}{\" \"}{.operation}{\"\n\"}{end}"'
```

Flux Operator's own view and a trace (should read as managed by the instance):

```bash
ssh navra.se-ansible 'sudo k3s kubectl -n flux-system get fluxreport,fluxinstance'
```

Web UI, from the Mac (ssh tunnel + port-forward, bound to localhost only; open
http://localhost:9080 ; Ctrl-C ends it):

```bash
ssh -L 9080:localhost:9080 navra.se-ansible 'sudo k3s kubectl -n flux-system port-forward svc/flux-operator 9080:9080'
```

Check in the UI: dashboard shows the instance, 3 controllers, the
`flux-system` Kustomization/GitRepository; no action buttons (reconcile,
suspend...) and no pod logs; Secrets are not viewable. Anything beyond that
contradicts this document: tell us before keeping it enabled.

Prove SOPS still works: push a throwaway `*.sops.yaml` Secret, see it applied,
then remove it (the earlier smoke test did exactly this).

### 12. Clean up

```bash
ssh navra.se-ansible 'sudo shred -u /root/flux-backup/secrets.yaml && sudo rmdir /root/flux-backup'
```

The stale annotation `prune: disabled` on the Flux objects is harmless; leave
it as a safety net.

## Rollback

Never run `kubectl delete fluxinstance`.

- After step 6, before step 7 (operator only): remove it, nothing depends on it:
  `kustomize build ... | ssh ... 'sudo k3s kubectl delete -f -'`, then step 10.
- After step 7, before step 9 (Git unchanged): stop the operator, put the old
  manifests back, resume.
  1. `kubectl -n flux-system annotate fluxinstance flux fluxcd.controlplane.io/reconcile=disabled`
  2. `kubectl -n flux-system scale deploy/flux-operator --replicas=0`
  3. `git -C ~/Git/gitops-prod show pre-flux-operator:clusters/jonsbo-n5/flux-system/gotk-components.yaml | ssh navra.se-ansible 'sudo k3s kubectl apply --server-side --force-conflicts -f -'`
     and the same for `gotk-sync.yaml`.
  4. Step 10 (resume). The idle operator, its CRDs and the FluxInstance can
     stay; to remove them later, first clear the FluxInstance finalizer
     (`patch ... -p '{"metadata":{"finalizers":null}}'`), only then delete.
- After step 9 (Git changed): same as above, but do steps 1-2 FIRST, then
  `git revert` the commit and push. Reverting Git while the operator is alive
  would prune the FluxInstance CRD, which makes the operator uninstall Flux.
- Secrets: untouched in every path. If the namespace is ever lost, recreate
  `flux-system` (new deploy key on the mirror) and `sops-age` (age key from the
  vault / password manager).

## Resource footprint

Measured today (Flux 2.10.1, bootstrapped): each controller ~1m CPU, 16-25 Mi.
Operator: upstream requests 10m / 64Mi, limits trimmed here to 1 CPU / 512Mi
(upstream 2 CPU / 1Gi). Footprint of the operator + web UI is NOT measured and
was not found in the docs: record `kubectl top pod -n flux-system` after the
cutover and adjust the patch in `flux-operator/kustomization.yaml`.
The web UI scrapes Metrics API (metrics-server is on in k3s) into memory
(~30 min window).

## Upgrades afterwards

- Operator: download the new `install.yaml` release asset, check its SHA-256
  against the GitHub digest, replace the file, update `flux-operator/README.md`,
  review the diff, commit.
- Flux: bump `spec.distribution.version` minor by minor in `flux-instance.yaml`.
- Project note: the operator is v0.x (API `fluxcd.controlplane.io/v1`), released
  every 1-4 weeks, licensed AGPL-3.0 (fine for self-hosting unmodified).
