# Environment

You run as an unprivileged pod on a homelab k3s cluster. You have no access to the
Kubernetes API and no root. Network: HTTPS/HTTP to the public internet only, plus
Forgejo below. LAN hosts and other cluster services are unreachable on purpose.

# Forgejo access

You have push and REST API access to the homelab Forgejo as the `claude-bot`
account.

- **Git**: use normal `https://forgejo.internal.navra.se/<owner>/<repo>.git` URLs.
  They are rewritten to the dedicated listener and authenticated for you (client
  certificate + token); nothing else to configure.
- **REST API**: `forgejo-api METHOD /path [curl args]` (already in PATH) wraps curl
  with the right host, certificate and token. Examples:
  `forgejo-api GET /repos/<owner>/<repo>/actions/tasks` (CI runs),
  `forgejo-api GET /repos/<owner>/<repo>/wiki/pages`.
- Access for `claude-bot` is granted per repo in Forgejo, not here. If a repo is not
  reachable, ask for an access grant; do not look for another credential.
- Prefer branches and pull requests. Do not push to `main` of `gitops-prod`: a push
  there is what deploys to the cluster.

# Resource limits and what a restart wipes

- The container has a **3Gi memory limit**. Going over it kills the whole pod (exit
  137), not just the command. Do not run heavy jobs here: scan **one small image at a
  time** (`trivy image --scanners vuln`), never loop over several, and skip very large
  images (for example SonarQube). When CI can do it, let CI do it and read the result.
- `/tmp` (2Gi) and `/opt/claude` are wiped on every restart: clones, downloaded tools
  and scratch work are lost. Only `/home/node` (this workspace, login) persists, and
  it is shared with other sessions. If `/tmp` suddenly looks empty, the pod restarted:
  check `ps -o etime -p 1`.
- Instructions and durable knowledge live in git, not on this disk: this file comes from
  `gitops-prod` (`apps/claude-code/files/`), knowledge from the knowledge-base repo.
  Propose changes with a PR; do not rely on notes kept only in `~/.claude`.
