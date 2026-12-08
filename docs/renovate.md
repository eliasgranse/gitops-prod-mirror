# Renovate

Renovate runs daily, on every push to main, and when a dashboard or PR checkbox is ticked, as a Forgejo Actions workflow (`.forgejo/workflows/renovate.yml`,
config `renovate.json`) and opens pull requests for new image versions (pinned by
digest), Flux versions and Helm charts. It never merges. **Merging a PR deploys it**
(Forgejo -> GitHub mirror -> Flux), so review the diff like any other change.

Run it by hand: Forgejo -> Homelab/gitops-prod -> Actions -> renovate -> Run workflow.

## One-time setup (Forgejo UI)

1. Create user `renovate-bot` (Site administration -> User accounts). Add it to
   Homelab/gitops-prod as a collaborator with **Write**.
2. As that user: Settings -> Applications -> new token with scopes
   `write:repository`, `write:issue`, `read:user`, `read:organization`.
3. Homelab/gitops-prod -> Settings -> Actions -> Secrets: add `RENOVATE_TOKEN`.
4. Add `RENOVATE_GITHUB_COM_TOKEN` (secret, repo or org): a fine-grained github.com token with no
   permissions, public repos read-only. Without it Renovate hits GitHub's anonymous rate limit
   and opens no PRs.
5. Make sure Actions are enabled for the repo (Settings -> Repository -> Actions).

## Notes

- Renovate image is pinned in the workflow; Renovate bumps that file's other
  dependencies, so update the image tag here by hand now and then.
- The vendored Flux Operator `install.yaml` is excluded (replace it by hand).

## Security scan (Trivy)

`.forgejo/workflows/scan.yml` runs Trivy on every PR, push to `main` and daily:
manifest misconfigurations (HIGH/CRITICAL) and fixable HIGH/CRITICAL CVEs in every
image referenced under `apps/` and `clusters/`. Trivy is a digest-pinned container
image (`TRIVY_IMAGE`, bumped by Renovate); the `trivy-action` GitHub Action is
deliberately not used (tag hijack in March 2026). The job has no secrets. A red run
is a signal, not a merge block, until branch protection requires it.
