# flux-operator

`install.yaml` is the unmodified release asset of
https://github.com/controlplaneio-fluxcd/flux-operator/releases/tag/v0.64.0
(published 2026-11-26).

    sha256  c22d6ad03445f3c9ba46d30fc9217637d37622d3010a2ae36aebff06960fccd6

Verify: `shasum -a 256 install.yaml` (must match the digest GitHub shows for the
asset, also listed in `flux-operator_0.64.0_checksums.txt` of the release).
Local changes live only in `kustomization.yaml` (drop the Namespace, trim
resources). Upgrade: replace `install.yaml` with the next release asset and
update the version and checksum here.
