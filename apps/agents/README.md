# agents

Baseline namespace for throwaway agent pods (one Job per task). It holds **no
workloads yet**: only the guard rails, so whatever runs here later starts locked
down.

- Pod Security `restricted` enforced.
- No Kubernetes API access (default ServiceAccount token not mounted).
- Ingress denied; egress limited to DNS, public 443/80 and Forgejo's mTLS
  listener (node IP, port 8444).
- ResourceQuota and LimitRange cap what the namespace can use.

Agents are expected to work through git PRs only; a human merges.

Adding an orchestrator (e.g. Kelos) or an agent Job is a separate change. A
controller needs its own namespace and RBAC review first.
