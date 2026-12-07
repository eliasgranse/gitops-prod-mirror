#!/bin/sh
# Main process of the claude-code pod (runs as uid 1000, HOME=/home/node on the PVC).
# Everything it writes is rewritten on every start, so a changed secret or a changed
# Forgejo address takes effect with a pod restart.
set -eu

H=/home/node
FJ="https://${FORGEJO_HOST}:${FORGEJO_MTLS_PORT}"

mkdir -p "$H/workspace" "$H/bin"
# install(1) replaces the destination file (unlink first) and sets the mode itself:
# a plain cp copies the read-only mode of the ConfigMap file (0444) and then fails with
# "Permission denied" on every restart after the first.
install -m 0755 /config/forgejo-api "$H/bin/forgejo-api"
# Read fresh at the start of each session in this directory.
install -m 0644 /config/WORKSPACE_CLAUDE.md "$H/workspace/CLAUDE.md"

# Git over the Forgejo mTLS listener. The insteadOf rewrite means plain
# https://forgejo.internal.navra.se/... URLs (clone URLs shown by Forgejo, existing
# remotes) work unchanged; the client certificate and the bot token are only ever
# offered to that one URL prefix.
git config --global "http.${FJ}/.sslCert" /etc/forgejo-mtls/tls.crt
git config --global "http.${FJ}/.sslKey" /etc/forgejo-mtls/tls.key
git config --global "url.${FJ}/.insteadOf" "https://${FORGEJO_HOST}/"
git config --global "credential.${FJ}.helper" \
  '!f() { echo "username=$CLAUDE_CODE_FORGEJO_USERNAME"; echo "password=$CLAUDE_CODE_FORGEJO_TOKEN"; }; f'
git config --global user.name "$CLAUDE_CODE_FORGEJO_USERNAME"
git config --global user.email "${CLAUDE_CODE_FORGEJO_USERNAME}@${FORGEJO_HOST}"

cd "$H/workspace"

# The one-time interactive login (kubectl exec -it ... claude) has not happened yet, or
# the workspace trust dialog was not accepted in it (`claude rc` then exits 1 with
# "Workspace not trusted"): wait instead of crash-looping (a crash loop backs off to
# 5 minutes, which would delay Remote Control long after the login is done).
trusted() {
  node -e 'try{const p=JSON.parse(require("fs").readFileSync(process.env.HOME+"/.claude.json","utf8")).projects||{};process.exit((p[process.cwd()]||{}).hasTrustDialogAccepted?0:1)}catch(e){process.exit(1)}'
}
while [ ! -s "$H/.claude/.credentials.json" ] || ! trusted; do
  echo "claude-code: not logged in or workspace not trusted yet, waiting. Run: kubectl -n claude-code exec -it deploy/claude-code -- claude  (accept the trust dialog)"
  sleep 15
done

exec claude rc
