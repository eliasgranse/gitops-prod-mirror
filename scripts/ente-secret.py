#!/usr/bin/env python3
"""Turn Ente's museum.yaml (on stdin) into an encrypted Secret and register the app.

Run from the root of a gitops-prod checkout on the Ente PR branch:
  ssh <server> cat /home/eliasgranse/my-ente/museum.yaml | python3 scripts/ente-secret.py

Needs only `sops` and the public key in .sops.yaml. The plaintext stays in memory
and in the pipe to sops: it is never printed or written to disk.
The only change to the config is db.host -> host-postgres.
"""
import base64, pathlib, re, subprocess, sys

SECRET = pathlib.Path("apps/ente/museum-config.sops.yaml")
APP = pathlib.Path("apps/ente/kustomization.yaml")
CLUSTER = pathlib.Path("clusters/jonsbo-n5/apps/kustomization.yaml")


def b64(text):
    return base64.b64encode(text.encode()).decode()


def add_line(path, after, line):
    text = path.read_text()
    if line not in text:
        if after not in text:
            sys.exit(f"{path}: could not find {after.strip()!r}, add {line.strip()!r} by hand")
        path.write_text(text.replace(after, after + line, 1))


def main():
    if not APP.exists():
        sys.exit("run this from the root of the gitops-prod checkout")
    config = sys.stdin.read()
    db = re.search(r"^db:[ \t]*\n((?:[ \t]+.*\n|[ \t]*\n|#.*\n)+)", config, re.M)
    if not db:
        sys.exit("no db: section on stdin, nothing written")
    block, hosts = re.subn(r"^([ \t]+host:)[ \t]*.*$", r"\1 host-postgres", db.group(1), flags=re.M)
    password = re.search(r"^[ \t]+password:[ \t]*(.+?)[ \t]*$", db.group(1), re.M)
    if hosts != 1 or not password:
        sys.exit("expected one db.host and a db.password, nothing written")
    value = password.group(1)
    if value[0] in "\"'" and value[-1] == value[0]:
        value = value[1:-1]
    config = config[: db.start(1)] + block + config[db.end(1) :]
    manifest = (
        "apiVersion: v1\nkind: Secret\nmetadata:\n  name: museum-config\n  namespace: ente\n"
        f"type: Opaque\ndata:\n  museum.yaml: {b64(config)}\n  db-password: {b64(value)}\n"
    )
    result = subprocess.run(
        ["sops", "--encrypt", "--input-type", "yaml", "--output-type", "yaml",
         "--filename-override", str(SECRET), "/dev/stdin"],
        input=manifest, capture_output=True, text=True,
    )
    if result.returncode != 0 or "ENC[" not in result.stdout:
        sys.exit(f"sops failed, nothing written:\n{result.stderr}")
    SECRET.write_text(result.stdout)
    add_line(APP, "  - host-services.yaml\n", "  - museum-config.sops.yaml\n")
    add_line(CLUSTER, "resources:\n", "  - ente.yaml\n")
    print(f"wrote {SECRET} and registered the app. Review with: git diff --stat")


main()
