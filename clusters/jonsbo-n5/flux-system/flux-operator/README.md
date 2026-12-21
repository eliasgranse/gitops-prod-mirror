# flux-operator

`install.yaml` is the unmodified release asset of
https://github.com/controlplaneio-fluxcd/flux-operator/releases/tag/v0.65.0
(updated here 2026-12-21).

    sha256  91b4e9ea07ebc2f515938b85a9118db49ef955235d6ac08d89a51bd2067dd613

Verify: `shasum -a 256 install.yaml` (must match the digest GitHub shows for the
asset, also listed in `flux-operator_0.65.0_checksums.txt` of the release).
Local changes live only in `kustomization.yaml` (drop the Namespace, trim
resources). Upgrade: replace `install.yaml` with the next release asset and
update the version and checksum here.
