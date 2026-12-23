#!/usr/bin/env bash
# Creates the Forgejo OAuth2 app for Scrutiny and the SOPS-encrypted Secret, then
# commits and pushes it. Nothing has to be copied or pasted.
# Run on the `scrutiny` branch: bash scripts/secret.sh
set -euo pipefail
umask 077

forgejo=https://forgejo.internal.navra.se
file=apps/scrutiny/scrutiny-env.sops.yaml

cd "$(dirname "$0")/.."
for cmd in git curl python3 openssl sops; do
  command -v "$cmd" >/dev/null || { echo "Missing command: $cmd" >&2; exit 1; }
done
if [ -e "$file" ]; then
  echo "$file already exists, delete it first to create a new one." >&2
  exit 1
fi

read -rp "Forgejo username [eliasgranse] (or 'manual'): " user
user=${user:-eliasgranse}
if [ "$user" = manual ]; then
  read -rp "Client ID: " client_id
  read -rsp "Client Secret: " client_secret; echo
else
  read -rp "Two-factor code (enter if none): " otp
  echo "curl now asks for your Forgejo password."
  response=$(curl -sS --fail-with-body -u "$user" ${otp:+-H "X-Forgejo-OTP: $otp"} \
    -H "Content-Type: application/json" \
    -d '{"name":"scrutiny","confidential_client":true,"redirect_uris":["https://scrutiny.internal.navra.se/oauth2/callback"]}' \
    "$forgejo/api/v1/user/applications/oauth2") || { echo "Forgejo said: $response" >&2; exit 1; }
  client_id=$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin)["client_id"])')
  client_secret=$(printf '%s' "$response" | python3 -c 'import json,sys; print(json.load(sys.stdin)["client_secret"])')
fi
[ -n "$client_id" ] && [ -n "$client_secret" ] || { echo "Empty client ID or secret." >&2; exit 1; }

# Remove the file again unless it ends up encrypted.
trap 'grep -q "ENC\[" "$file" 2>/dev/null || rm -f -- "$file"' EXIT
cat > "$file" <<END
apiVersion: v1
kind: Secret
metadata:
  name: scrutiny-env
  namespace: scrutiny
stringData:
  client-id: "$client_id"
  client-secret: "$client_secret"
  cookie-secret: "$(openssl rand -hex 16)"
  influxdb-token: "$(openssl rand -hex 32)"
  influxdb-password: "$(openssl rand -hex 16)"
END
sops --encrypt --in-place "$file"
grep -q "ENC\[" "$file" || { echo "Encryption failed." >&2; exit 1; }

git add "$file"
git commit -m "feat(scrutiny): add secret" -- "$file"
git push
echo "Done."
