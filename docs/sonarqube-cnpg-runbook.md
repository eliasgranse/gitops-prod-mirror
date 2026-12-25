# Move SonarQube's database to CloudNativePG

Same pattern as Hinode. Downtime is from step 3 to step 6. The old database on the host is not touched.

**Laptop** means a clone of gitops-prod on your Mac. **Server** means an SSH session on jonsbo.
If something does not look as described, stop and send the output to Claude, without passwords.

## Step 1: add the password Secret, then merge this PR

The new role gets the same password SonarQube already uses.

**Laptop:**

```sh
# Switch to the branch of this PR
git fetch && git switch claude/sonarqube-cnpg-db
```

```sh
# Show the current password, and copy it
sops -d apps/sonarqube/sonarqube-env.sops.yaml
```

```sh
# Create the new Secret; it is encrypted when you save and close
sops apps/postgres/sonarqube-db.sops.yaml
```

Replace everything with this:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: sonarqube-db
  namespace: postgres
  labels:
    cnpg.io/reload: "true"
type: kubernetes.io/basic-auth
stringData:
  username: sonarqube
  password: "paste-here"
```

```sh
# Commit and push; the file must show only ENC[...] values
git add apps/postgres/sonarqube-db.sops.yaml && git commit -m "add sonarqube db secret" && git push
```

Merge this PR. Do not merge it without the Secret.

## Step 2: check the empty database

**Server:**

```sh
# Fetch the merge (the GitHub mirror can take a few minutes)
sudo flux reconcile source git flux-system --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# sonarqube must show APPLIED true (wait a few minutes if it is missing)
sudo k3s kubectl -n postgres get databases.postgresql.cnpg.io
```

## Step 3: stop SonarQube

```sh
# Stop Flux from starting it again
sudo flux suspend kustomization sonarqube --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# Stop the pod
sudo k3s kubectl -n sonarqube scale deploy sonarqube --replicas=0
```

```sh
# Wait until no pod is left
sudo k3s kubectl -n sonarqube get pods
```

## Step 4: copy the data

```sh
# Dump the host database
sudo -u postgres pg_dump -Fc sonarqube -f /var/tmp/sonarqube-to-cnpg.dump
```

```sh
# Restore it into CloudNativePG; no output means success
sudo cat /var/tmp/sonarqube-to-cnpg.dump | sudo k3s kubectl -n postgres exec -i postgres-1 -c postgres -- pg_restore -d sonarqube --no-owner --role=sonarqube --exit-on-error
```

```sh
# Count projects and users on the host
sudo -u postgres psql -d sonarqube -c 'select (select count(*) from projects) as projects, (select count(*) from users) as users'
```

```sh
# The same numbers in the new database
sudo k3s kubectl -n postgres exec postgres-1 -c postgres -- psql -d sonarqube -c 'select (select count(*) from projects) as projects, (select count(*) from users) as users'
```

## Step 5: switch

Merge the switch PR, [gitops-prod #44](https://forgejo.internal.navra.se/Homelab/gitops-prod/pulls/44).

## Step 6: start SonarQube

```sh
# Fetch the merge; the revision must be the new commit
sudo flux reconcile source git flux-system --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# Start SonarQube again with the new address
sudo flux resume kustomization sonarqube --kubeconfig /etc/rancher/k3s/k3s.yaml
```

```sh
# 1/1 Running, which can take up to 10 minutes
sudo k3s kubectl -n sonarqube get pods
```

Open https://sonarqube.internal.navra.se, log in and check that the projects are there.

## Step 7: afterwards

Merge [server-mgmt #66](https://forgejo.internal.navra.se/Homelab/server-mgmt/pulls/66) and run, on the laptop in server-mgmt:

```sh
# Stop the nightly dumps of the two old databases
git switch main && git pull && ansible-playbook playbooks/playbook.yaml --tags backup --diff
```

```sh
# Server: delete the temporary dump
sudo rm /var/tmp/sonarqube-to-cnpg.dump
```

## Going back

Revert the merge of the switch PR, then run step 6 again. Anything written after the switch exists only in the new database.

## How it went

| Step | Date | Outcome and deviations |
|---|---|---|
