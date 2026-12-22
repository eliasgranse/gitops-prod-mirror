# Flytta Ente till K3s: guide att köra själv

Det här är en körguide för en människa. Kör ett kommando i taget. Varför och bakgrund finns i
`docs/ente-k3s-migration.md` i server-mgmt. Fyll i [Så gick det](#så-gick-det) medan du kör.

## Vad som händer

Bara appen flyttar. Databasen (`ente_db` i Postgres) och bilderna (RustFS, cirka 640 GB) ligger kvar
på servern, så inget stort kopieras.

| Del | Idag | Efter flytten |
|---|---|---|
| museum (API) och web | docker compose i `~/my-ente` | poddar i K3s, namespace `ente` |
| Databas och bilder | på servern | oförändrat |
| Trafiken | Caddy till `localhost:8080` och `3000-3006` | Caddy till Traefik (`10.43.0.80`) till podden |

**Compose och podden får aldrig köra samtidigt.** Två museum mot samma databas kan förstöra data.

Nertiden börjar i steg 5 och är normalt under en timme. Allt före det påverkar inte användarna.

## Innan du börjar

- **Servern** betyder en SSH-session till jonsbo. **Datorn** betyder din Mac, i en klonad repo-mapp.
- Om något inte ser ut som under "Du ska se", stanna och skicka utskriften till Claude. Ta bort lösenord och nycklar först.
- Byt inte version på Ente under flytten.
- Undantagen för kända sårbarheter i PR 29 gäller de två gamla images och går ut 2027-01-22. Uppgradera Ente som ett eget jobb efter flytten.

## Steg 0: be om tre PR:er

Skriv "öppna PR:erna" till Claude. Merga dem inte förrän guiden säger till.

- **PR A** (server-mgmt): en rad i `pg_hba.conf` så att poddar får logga in i `ente_db`.
- **PR B** (gitops-prod): `replicas: 1` för museum och web. Det är startknappen.
- **PR C** (server-mgmt): Caddy pekar Entes åtta adresser mot Traefik.

Ingen brandväggsändring ska behövas: port 5432 är redan öppen för poddar och 443 är öppen för alla.
Det testas i steg 3. Kör inte `--tags firewall`, eftersom den återställer hela brandväggen.

## Steg 1: lägg in hemligheten och merga PR 29

PR 29 skapar allt i klustret men startar noll poddar.

**Datorn**, i `gitops-prod`:

```sh
# Hämtar PR-grenen och byter till den
git fetch && git switch claude/ente-k3s-manifests
```

```sh
# Krypterar museum.yaml till en SOPS-secret, klartexten sparas inte (byt <server> mot ditt ssh-namn)
ssh <server> cat /home/eliasgranse/my-ente/museum.yaml | python3 scripts/ente-secret.py
```

```sh
# Visar vad skriptet ändrade
git status
```

Du ska se en ny fil `museum-config.sops.yaml` och två ändrade `kustomization.yaml`.

```sh
# Sparar ändringarna
git add -A && git commit -m "ente: add museum-config secret"
```

```sh
# Hämtar det som tillkommit på grenen och skickar upp din commit
git pull --rebase && git push
```

Vänta tills kontrollerna är gröna och merga PR 29. Flux läser en GitHub-spegel, så det kan ta några minuter.

**Servern:**

```sh
# Visar om Flux har lagt in Ente
sudo k3s kubectl -n flux-system get kustomization ente
```

```sh
# Visar vad som finns i namespace ente
sudo k3s kubectl -n ente get deploy,svc,ingress,secret
```

Du ska se `READY True`, båda deployments på `0/0` och secreten `museum-config`.

## Steg 2: släpp in poddarna i databasen (PR A)

**Datorn**, i `server-mgmt`, på grenen för PR A:

```sh
# Visar vad som skulle ändras, utan att ändra något
ansible-playbook playbooks/playbook.yaml --tags postgresql --check --diff
```

Du ska se en ny rad för `ente_db`, `ente_user` och `10.42.0.0/16`. Syns andra ändringar, stanna.

```sh
# Lägger in raden och laddar om Postgres
ansible-playbook playbooks/playbook.yaml --tags postgresql
```

Merga PR A när det gått bra.

## Steg 3: testa nätet och inloggningen

**Servern:**

```sh
# Testar att en podd når Postgres (5432) och Caddy (443)
sudo k3s kubectl run nettest --rm -it --restart=Never --image=busybox:1.37 -- sh -c 'nc -zw3 192.168.5.17 5432 && nc -zw3 192.168.5.17 443 && echo OK'
```

Du ska se `OK`.

```sh
# Loggar in i databasen från en podd, skriv db-lösenordet ur museum.yaml (tryck Enter om ingen fråga syns)
sudo k3s kubectl run pgtest --rm -it --restart=Never --image=postgres:18-alpine -- psql -h 192.168.5.17 -U ente_user -d ente_db -W -c 'select version, dirty from schema_migrations'
```

Du ska se en rad med ett versionsnummer (125 den 2026-12-07) och `f`.

## Steg 4: kontrollera att det är samma version

**Servern**, i `/home/eliasgranse/my-ente`:

```sh
# Visar vilken image museum kör just nu
docker image inspect --format '{{.RepoDigests}}' "$(docker inspect --format '{{.Image}}' "$(docker compose ps -q museum)")"
```

```sh
# Samma sak för web
docker image inspect --format '{{.RepoDigests}}' "$(docker inspect --format '{{.Image}}' "$(docker compose ps -q web)")"
```

Du ska se att museum har en digest som börjar `sha256:e9e06eb0` och web `sha256:d9fe1148`.
Annars, stanna: då måste manifesten ändras först.

## Steg 5: stoppa compose och säkra data (nertiden börjar)

Säg till användarna först. Kör allt på **servern**.

```sh
# Går till Entes mapp
cd /home/eliasgranse/my-ente
```

```sh
# Stoppar Ente, så att ingen skriver till databasen
docker compose stop museum web
```

```sh
# Skapar en mapp som bara postgres kommer åt
sudo install -d -m 700 -o postgres /var/tmp/ente-pre-k3s
```

```sh
# Tar en färsk dump av databasen
sudo -u postgres pg_dump -Fc -f /var/tmp/ente-pre-k3s/ente_db.dump ente_db
```

```sh
# Skapar en tom testdatabas
sudo -u postgres createdb ente_restoretest
```

```sh
# Läser in dumpen i testdatabasen
sudo -u postgres pg_restore --no-owner -d ente_restoretest /var/tmp/ente-pre-k3s/ente_db.dump
```

```sh
# Räknar användare och filer i originalet
sudo -u postgres psql -d ente_db -c 'select (select count(*) from users) as users, (select count(*) from files) as files'
```

```sh
# Räknar samma sak i testdatabasen
sudo -u postgres psql -d ente_restoretest -c 'select (select count(*) from users) as users, (select count(*) from files) as files'
```

Du ska se exakt samma siffror.

```sh
# Tar bort testdatabasen
sudo -u postgres dropdb ente_restoretest
```

```sh
# Tar en ögonblicksbild av bilderna
sudo zfs snapshot hdd-pool/rustfs@pre-ente-k3s
```

## Steg 6: starta poddarna (PR B)

Merga PR B. Flux startar poddarna inom några minuter.

**Servern:**

```sh
# Följer poddarna, avsluta med Ctrl+C
sudo k3s kubectl -n ente get pods -w
```

Du ska se båda som `1/1 Running`.

```sh
# Visar museums logg
sudo k3s kubectl -n ente logs deploy/museum --tail=50
```

Du ska se att databasen konfigurerades och ingen migrering. Fel om `localhost:3200` är gamla och ofarliga.

```sh
# Testar API:t genom Traefik
curl -s -H 'Host: api.ente.navra.se' http://10.43.0.80/ping
```

Du ska få ett svar, inte `404` eller `Bad Gateway`. Fastnar en podd, kör
`sudo k3s kubectl -n ente describe pods` och skicka det till Claude. Poddarna har aldrig startats med
de här begränsningarna, så det är den troligaste platsen för problem.

## Steg 7: byt trafiken i Caddy (PR C)

**Datorn**, i `server-mgmt`, på grenen för PR C:

```sh
# Visar ändringen i Caddyfile utan att göra den
ansible-playbook playbooks/playbook.yaml --tags caddyfile --check --diff
```

```sh
# Lägger in den och laddar om Caddy
ansible-playbook playbooks/playbook.yaml --tags caddyfile
```

Testa sedan i webben och i en telefon:

- [ ] Logga in
- [ ] Bläddra och öppna några bilder
- [ ] Ladda upp en testbild och radera den
- [ ] Öppna en delad albumlänk

Fungerar allt, merga PR C. Nertiden är slut.

## Om något går fel: backa

Ordningen är viktig: **stäng av poddarna först, starta compose sist.** Databas och bilder är desamma,
så ingen data går förlorad. Har du inte mergat PR B än behövs bara det sista kommandot.

**Datorn**, i `gitops-prod`:

```sh
# Går till senaste main
git switch main && git pull
```

```sh
# Sätter tillbaka noll poddar
sed -i '' 's/replicas: 1/replicas: 0/' apps/ente/museum.yaml apps/ente/web.yaml
```

```sh
# Sparar och skickar upp
git commit -am "ente: back to replicas 0" && git push
```

**Servern** (vänta tills listan är tom):

```sh
# Visar om några poddar finns kvar
sudo k3s kubectl -n ente get pods
```

**Datorn**, i `server-mgmt`, bara om du hann till steg 7 (har du redan mergat PR C, be om en revert först):

```sh
# Går tillbaka till main och lägger in den gamla Caddy-konfigurationen
git switch main && ansible-playbook playbooks/playbook.yaml --tags caddyfile
```

**Servern**, i `/home/eliasgranse/my-ente`:

```sh
# Startar gamla Ente igen
docker compose up -d
```

Dumpen och ögonblicksbilden behövs bara om data blivit fel. Återläs inte på egen hand, ta det med Claude.

## Efter en till två veckor

Städa bort compose, gamla portar i brandväggen, dumpen och ögonblicksbilden. De stegen skrivs då.
Kör inte `docker compose up` i `my-ente` under tiden.

## Så gick det

Guiden är skriven 2026-12-22 och ännu inte körd. Fyll i efter varje steg, även det som avvek.

| Steg | Datum | Utfall och avvikelser |
|---|---|---|
| 1 Hemlighet och PR 29 | | |
| 2 pg_hba | | |
| 3 Nät och inloggning | | |
| 4 Version | | |
| 5 Stopp och backup | | |
| 6 Poddar | | |
| 7 Caddy | | |
