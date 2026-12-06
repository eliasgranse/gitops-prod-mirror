# gitops-prod

Cluster manifests for the single-node k3s cluster on `jonsbo-n5`, reconciled by
[Flux](https://fluxcd.io). Canonical repo: `Homelab/gitops-prod` on Forgejo.
Flux does **not** read Forgejo: it reads a private **GitHub mirror** of this repo
(so the cluster keeps syncing while Forgejo is down) with a read-only deploy key.
That key can read this repo only, never the Ansible repo (host config, vault).

The host itself (k3s install, firewall, Caddy, backups) is managed by the Ansible
repo `Homelab/server-mgmt`; see its `docs/k3s-phase1.md` for setup, bootstrap and rollback.

## Layout

```
clusters/jonsbo-n5/
  kustomization.yaml          # what the cluster reconciles (explicit resource list)
  flux-system/
    kustomization.yaml
    gotk-sync.yaml            # GitRepository (GitHub mirror) + root Kustomization (SOPS)
    gotk-components.yaml      # Flux controllers, generated, see below (not committed yet)
.sops.yaml                    # SOPS rules (age public key)
```

The root Kustomization `flux-system` points at `./clusters/jonsbo-n5`. New services
are added as directories next to `clusters/` (e.g. `apps/<name>/`) and referenced from
`clusters/jonsbo-n5/kustomization.yaml`, one Kustomization per service.

## Flux controllers

`gotk-components.yaml` is generated, not hand-written, and committed so Flux upgrades
are a reviewed diff:

```bash
flux install --version=v2.10.1 --components=source-controller,kustomize-controller,helm-controller \
  --export > clusters/jonsbo-n5/flux-system/gotk-components.yaml
```

## Secrets

Secrets are encrypted with SOPS + age, only `data`/`stringData` (see `.sops.yaml`),
and named `*.sops.yaml`. Flux decrypts them with the `sops-age` Secret in the cluster.
**Keys never go in Git**: not the age private key (`AGE-SECRET-KEY-...`), not the deploy
key, not an unencrypted Secret. `.gitignore` blocks the usual key file names; it is a
safety net, not a substitute for care. Where the keys live and how to back them up:
`docs/k3s-phase1.md` in the Ansible repo.
