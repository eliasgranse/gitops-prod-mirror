# Stalwart settings from git

`apps/stalwart-config/plan.ndjson` describes Stalwart settings. A Job in the cluster
applies it with `stalwart-cli` whenever the file changes, then reloads settings.

Limits:

- Removing an object from the file does not delete it on the server.
- A change made in the WebUI stays until the Job runs again, then the file wins
  for the fields it lists.
- No secrets in the file. Keep object types that hold secrets (stores, relay route,
  DKIM, ACME, DNS provider, accounts) in the WebUI for now.

## First-time setup (on the Mac, at home)

Create an API key first: WebUI, Account Manager, Credentials, API keys.
The key can do what its account can do, so treat it like the admin password.

```sh
# Go to the repository and switch to the pull request branch.
cd ~/Git/gitops-prod && git fetch && git switch stalwart-config

# Install the CLI.
brew install stalwartlabs/tap/stalwart-cli

# Point the CLI at the server.
export STALWART_URL=https://stalwart.navra.se

# Paste the API key (not shown, not saved in shell history).
read -s STALWART_TOKEN && export STALWART_TOKEN

# Export a first set of settings. This only reads from the server.
stalwart-cli snapshot SystemSettings Domain NetworkListener --output apps/stalwart-config/plan.ndjson
```

If the snapshot says that a type is referenced but not selected, run it again with
`--allow-unresolved TheType` (comma-separated for several). Those links are then left
out of the file.

```sh
# Look through the file: there must be no passwords or keys in it.
less apps/stalwart-config/plan.ndjson

# Write the API key into a Secret file.
printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: stalwart-cli\n  namespace: stalwart\ntype: Opaque\nstringData:\n  STALWART_TOKEN: %s\n' "$STALWART_TOKEN" > apps/stalwart-config/stalwart-cli.sops.yaml

# Encrypt it before it goes anywhere near git.
sops --encrypt --in-place apps/stalwart-config/stalwart-cli.sops.yaml

# Check that the value is encrypted (should show ENC[...).
grep STALWART_TOKEN apps/stalwart-config/stalwart-cli.sops.yaml

# Commit and push.
git add apps/stalwart-config && git commit -m "feat(stalwart): first settings plan" && git push
```

## Turning it on

After the plan has been reviewed, add `- stalwart-config.yaml` to
`clusters/jonsbo-n5/apps/kustomization.yaml` and merge. The first run applies what was
just exported, so it should change nothing.

```sh
# Follow the result on the server.
ssh navra.se-ansible "sudo k3s kubectl -n stalwart logs job/stalwart-apply --all-containers"
```

## Changing a setting later

Edit `plan.ndjson` (or make the change in the WebUI and export again), open a pull
request, and merge. Check the file first:

```sh
# Validates the file without sending anything.
stalwart-cli apply --file apps/stalwart-config/plan.ndjson --dry-run
```
