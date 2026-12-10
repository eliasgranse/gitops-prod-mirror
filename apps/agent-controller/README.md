# agent-controller (DRAFT, not registered)

Not referenced from `clusters/`, so Flux does not deploy it. To go live:

1. Merge the `agents` baseline (done) and create the secrets below.
2. Add `clusters/jonsbo-n5/apps/agent-controller.yaml` (copy `agents.yaml`).
3. Pin both images by digest; set `ALLOWED_USERS`.
4. Add an Ingress (Traefik, plain HTTP behind Caddy) for the webhook host and a Caddy
   route; create the Forgejo webhook (event: issue comments, issues) with the secret.
5. Run in `DRY_RUN=true`, compare the logs with a real delivery, then switch to false.

Secrets (SOPS, need the age key; I cannot create them):

| Secret | Namespace | Keys |
|---|---|---|
| `agent-controller-webhook` | agent-controller | `secret` |
| `forgejo-pull` | agent-controller, agents | `.dockerconfigjson` |
| `agent-forgejo` | agents | `token-answer` (read + issue comment), `token-implement` (push, PR) |
| `agent-forgejo-mtls` | agents | `tls.crt`, `tls.key` |
| `agent-claude` | agents | `token` (`claude setup-token`) |

The `agents` NetworkPolicy already allows Forgejo (8444) and the internet; the Jobs
need nothing else.
