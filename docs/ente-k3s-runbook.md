# Moving Ente to k3s: a runbook to follow by hand

This runbook is meant for a human. Run one command at a time. The reasoning and background are in
`docs/ente-k3s-migration.md` in server-mgmt. Fill in [How it went](#how-it-went) as you go.

## What happens

Only the app moves. The database (`ente_db` in Postgres) and the photos (RustFS, about 640 GB) stay
on the server, so nothing large is copied.

| Part | Today | After the move |
|---|---|---|
| museum (API) and web | docker compose in `~/my-ente` | pods in k3s, namespace `ente` |
| Database and photos | on the server | unchanged |
| Traffic | Caddy to `localhost:8080` and `3000-3006` | Caddy to Traefik (`10.43.0.80`) to the pod |

**Compose and the pods must never run at the same time.** Two museums on one database can corrupt data.

Downtime starts at step 5 and is normally under an hour. Nothing before that affects users.

## Before you start

- **Server** means an SSH session on jonsbo. **Laptop** means your Mac, in a cloned repo.
- If something does not match "You should see", stop and send the output to Claude. Remove passwords and keys first.
- Do not change the Ente version during the move.
- The vulnerability exceptions in PR 29 cover the two old images and expire on 2027-01-22. Upgrade Ente as a separate job after the move.

## Step 0: the three other PRs

They are already open. Do not merge them until this runbook says so.

- **PR A**, [server-mgmt #58](https://forgejo.internal.navra.se/Homelab/server-mgmt/pulls/58): one `pg_hba.conf` rule so pods can log in to `ente_db`. Step 2.
- **PR B**, [gitops-prod #31](https://forgejo.internal.navra.se/Homelab/gitops-prod/pulls/31): `replicas: 1` for museum and web. This is the start button. Step 6.
- **PR C**, [server-mgmt #59](https://forgejo.internal.navra.se/Homelab/server-mgmt/pulls/59): Caddy points Ente's eight hostnames at Traefik. Step 7.

No firewall change should be needed: port 5432 is already open to pods and 443 is open to everyone.
Step 3 tests this. Do not run `--tags firewall`, because it resets the whole firewall.

## Step 1: add the secret and merge PR 29

PR 29 creates everything in the cluster but starts no pods.

The config is split in two. Everything that is not secret is already in `apps/ente/config/museum.yaml`.
You only create the secrets file, `credentials.yaml`, by hand. museum merges the two.

**Laptop**, in `gitops-prod`:

```sh
# Fetches the PR branch and switches to it
git fetch && git switch claude/ente-k3s-manifests && git pull
```

```sh
# Shows the current config, including secrets (replace <server> with your ssh name)
ssh <server> cat /home/eliasgranse/my-ente/museum.yaml
```

Compare the values that are not secret with `apps/ente/config/museum.yaml`. `db.host` is meant to differ.
If anything else differs, stop.

```sh
# Opens a new file in nano; it is encrypted when you save and quit
EDITOR=nano sops apps/ente/museum-credentials.sops.yaml
```

Delete all the example text and paste this. Then copy each value from the output above, exactly as written there:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: museum-credentials
  namespace: ente
stringData:
  credentials.yaml: |
    db:
      password:
    s3:
      b2-eu-cen:
        key:
        secret:
      wasabi-eu-central-2-v3:
        key:
        secret:
      scw-eu-fr-v3:
        key:
        secret:
    key:
      encryption:
      hash:
    jwt:
      secret:
    internal:
      hardcoded-ott:
        emails:
          -
```

Put a space after each `:` and `-` before the value. Copy every line of the `emails` list.
Save with Ctrl+O and Enter, then quit with Ctrl+X.

```sh
# Shows the saved file
cat apps/ente/museum-credentials.sops.yaml
```

You should see `credentials.yaml: ENC[...]` and no readable passwords or keys. If you see any, stop and do not commit.

Now add one line in each of two files, under `resources:`:

- `  - museum-credentials.sops.yaml` in `apps/ente/kustomization.yaml`
- `  - ente.yaml` in `clusters/jonsbo-n5/apps/kustomization.yaml`

```sh
# Shows what you changed
git status
```

You should see the new file `museum-credentials.sops.yaml` and two changed `kustomization.yaml` files.

```sh
# Commits the changes
git add apps clusters && git commit -m "ente: add museum-credentials secret"
```

```sh
# Gets anything added to the branch and pushes your commit
git pull --rebase && git push
```

Wait for the checks to pass and merge PR 29 (with a merge commit, not squash or rebase, so PR B still applies cleanly). Flux reads a GitHub mirror, so it can take a few minutes.

**Server:**

```sh
# Shows whether Flux has applied Ente
sudo k3s kubectl -n flux-system get kustomization ente
```

```sh
# Shows what is in the ente namespace
sudo k3s kubectl -n ente get deploy,svc,ingress,secret,configmap
```

You should see `READY True`, both deployments at `0/0` the secret `museum-credentials` and a ConfigMap `museum-config-...`.

## Step 2: let the pods into the database (PR A)

**Laptop**, in `server-mgmt`:

```sh
# Switches to the PR A branch
git fetch && git switch claude/ente-pg-hba
```

```sh
# Shows what would change, without changing anything
ansible-playbook playbooks/playbook.yaml --tags postgresql --check --diff
```

You should see one new line for `ente_db`, `ente_user` and `10.42.0.0/16`. If there are other changes, stop.

```sh
# Adds the line and reloads Postgres
ansible-playbook playbooks/playbook.yaml --tags postgresql
```

Merge PR A when it has worked.

## Step 3: test the network and the login

**Server:**

```sh
# Tests that a pod reaches Postgres (5432) and Caddy (443)
sudo k3s kubectl run nettest --rm -it --restart=Never --image=busybox:1.37 -- sh -c 'nc -zw3 192.168.5.17 5432 && nc -zw3 192.168.5.17 443 && echo OK'
```

You should see `OK`.

```sh
# Logs in to the database from a pod, type db.password from museum.yaml (press Enter if no prompt shows)
sudo k3s kubectl run pgtest --rm -it --restart=Never --image=postgres:18-alpine -- psql -h 192.168.5.17 -U ente_user -d ente_db -W -c 'select version, dirty from schema_migrations'
```

You should see one row with a version number (125 on 2026-12-07) and `f`.

## Step 4: check that the version is the same

**Server**, in `/home/eliasgranse/my-ente`:

```sh
# Shows which image museum is running now
docker image inspect --format '{{.RepoDigests}}' "$(docker inspect --format '{{.Image}}' "$(docker compose ps -q museum)")"
```

```sh
# The same for web
docker image inspect --format '{{.RepoDigests}}' "$(docker inspect --format '{{.Image}}' "$(docker compose ps -q web)")"
```

You should see a museum digest starting `sha256:e9e06eb0` and a web digest starting `sha256:d9fe1148`.
If not, stop: the manifests must be changed first.

## Step 5: stop compose and secure the data (downtime starts)

Tell the users first. Run everything on the **server**.

```sh
# Goes to the Ente directory
cd /home/eliasgranse/my-ente
```

```sh
# Stops Ente, so nothing writes to the database
docker compose stop museum web
```

```sh
# Runs the nightly backup jobs now: database dumps and a copy of ~/my-ente into hdd-pool/backups
sudo systemctl start backup-postgres-dump.service backup-rsync.service
```

The command returns when both are done, and prints nothing if they succeed.

```sh
# Shows that today's dump of the Ente database exists
sudo ls -l /mnt/hdd-pool/backups/postgres/ente_db-$(date +%Y%m%d).dump
```

```sh
# Creates an empty test database
sudo -u postgres createdb ente_restoretest
```

```sh
# Restores the dump into the test database
sudo -u postgres pg_restore --no-owner -d ente_restoretest /mnt/hdd-pool/backups/postgres/ente_db-$(date +%Y%m%d).dump
```

```sh
# Counts users and files in the original
sudo -u postgres psql -d ente_db -c 'select (select count(*) from users) as users, (select count(*) from files) as files'
```

```sh
# Counts the same in the test database
sudo -u postgres psql -d ente_restoretest -c 'select (select count(*) from users) as users, (select count(*) from files) as files'
```

You should see exactly the same numbers.

```sh
# Removes the test database
sudo -u postgres dropdb ente_restoretest
```

```sh
# Takes a snapshot of the photos and of the backups you just made
sudo zfs snapshot hdd-pool/rustfs@pre-ente-k3s hdd-pool/backups@pre-ente-k3s
```

## Step 6: start the pods (PR B)

Merge PR B (its target must be `main`). Flux starts the pods within a few minutes.

**Server:**

```sh
# Watches the pods, quit with Ctrl+C
sudo k3s kubectl -n ente get pods -w
```

You should see both as `1/1 Running`.

```sh
# Shows the museum log
sudo k3s kubectl -n ente logs deploy/museum --tail=50
```

You should see that the database was configured and no migration ran. Errors about `localhost:3200` are old and harmless.

```sh
# Tests the API through Traefik
curl -s -H 'Host: api.ente.navra.se' http://10.43.0.80/ping
```

You should get a response, not `404` or `Bad Gateway`. If a pod is stuck, run
`sudo k3s kubectl -n ente describe pods` and send it to Claude. The pods have never been started with
these restrictions, so this is the most likely place for problems.

## Step 7: switch the traffic in Caddy (PR C)

**Laptop**, in `server-mgmt`:

```sh
# Switches to the PR C branch
git fetch && git switch claude/ente-caddy-traefik
```

If PR C is already merged, run `git switch main && git pull` instead. Without the pull, Ansible applies the old Caddyfile.

```sh
# Shows the Caddyfile change without making it
ansible-playbook playbooks/playbook.yaml --tags caddyfile --check --diff
```

```sh
# Applies it and reloads Caddy
ansible-playbook playbooks/playbook.yaml --tags caddyfile
```

Then test on the web and on a phone:

- [ ] Log in
- [ ] Browse and open some photos
- [ ] Upload a test photo and delete it
- [ ] Open a shared album link

If everything works, merge PR C. The downtime is over.

### Optional: copy to the backup disk

Both snapshots are on the same pool as the originals. To also get them onto the removable disk, plug it
in and run this on the **server**. It can take hours and does not have to finish before step 6.

```sh
# Starts a tmux session, so the copy survives a dropped SSH connection
tmux new -s backup
```

```sh
# Copies the datasets, including the new snapshots, to the backup disk
sudo backup-to-disk
```

Unplug the disk only when you see `Safe to unplug`.

## If something goes wrong: roll back

The order matters: **stop the pods first, start compose last.** The database and photos are the same,
so no data is lost. If you have not merged PR B yet, you only need the last command.

**Laptop**, in `gitops-prod`:

```sh
# Goes to the latest main
git switch main && git pull
```

```sh
# Sets the pods back to zero
sed -i '' 's/replicas: 1/replicas: 0/' apps/ente/museum.yaml apps/ente/web.yaml
```

```sh
# Commits and pushes
git commit -am "ente: back to replicas 0" && git push
```

**Server** (wait until the list is empty):

```sh
# Shows whether any pods are left
sudo k3s kubectl -n ente get pods
```

**Laptop**, in `server-mgmt`, only if you got to step 7 (if you already merged PR C, ask for a revert first):

```sh
# Goes back to main and applies the old Caddy configuration
git switch main && ansible-playbook playbooks/playbook.yaml --tags caddyfile
```

**Server**, in `/home/eliasgranse/my-ente`:

```sh
# Starts the old Ente again
docker compose up -d
```

The dump and the snapshot are only needed if data has gone wrong. Do not restore on your own, work through it with Claude.

## After one to two weeks

Remove compose, the old firewall ports and the two snapshots. Those steps will be written then.
Do not run `docker compose up` in `my-ente` in the meantime.

## How it went

Written and run on 2026-12-22.

| Step | Date | Outcome and deviations |
|---|---|---|
| 1 Secret and PR 29 | 2026-12-22 | Secret added by hand, PR 29 merged. |
| 2 pg_hba | 2026-12-22 | PR 58 merged, then applied from `main`. |
| 3 Network and login | 2026-12-22 | Both OK, schema version 125. The first login attempt failed at the password prompt. |
| 4 Version | 2026-12-22 | Both image digests matched. |
| 5 Stop and backup | 2026-12-22 | Compose stopped and backup jobs run. Restore check gave the same user and file counts. Snapshots taken. |
| 6 Pods | 2026-12-22 | PR 31 merged, `/ping` through Traefik answered `pong`. |
| 7 Caddy | 2026-12-22 | The first Ansible run did not change the server: Caddy still pointed at `localhost:8080` and returned 502. The likely cause was a local `main` that had not been pulled. PR 59 is merged; the fix was to pull and run again. |
| Smoke test | 2026-12-22 | Web login, photos (also in a private window) and upload work. Shared album link not tested. Phone and deleting the test photo: not recorded. |
