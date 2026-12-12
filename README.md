# otelcol-contrib v0.167.0 — Multi-Tenant OTLP `profiles` Build

Build reproductible de l'image complète **`otelcol-contrib` (`v0.167.0`)** (`linux/amd64`) avec support complet du partitionnement multi-tenant pour le signal OTLP `profiles`, publiée sous :

- **`ghcr.io/smehboub/otelcol-contrib:0.167.0-profile-tenant`**

Cette image remplace `otel/opentelemetry-collector-contrib:0.167.0` pour le DaemonSet `collectors.daemon` (`partitioning` + `headers_setter` avec `--feature-gates=service.profilesSupport`), tandis que `collectors.profiler` reste sur l'image officielle `opentelemetry-collector-ebpf-profiler:0.167.0`.

## PRs upstream intégrées (socle `v0.167.0` / `pdata v1.73.0`)

### `open-telemetry/opentelemetry-collector` (core)
1. **core#16300** (`c4d69b1c`) — `[pdata/pprofile] Add the zero value entries in Profiles.MergeTo when the destination is empty` (le socle `v0.167.0` inclut déjà `otlp.EnsureProfilesDictionaryZeroEntries` dans `MergeTo`; ce patch complète avec les tests de non-régression sur destination vide et maintient `EnsureProfilesDictionaryZeroEntries` dans `NewMerger`).
2. **core#16267** (`71c672ca`, inclut **#16266**) — `[pdata/pprofile] Add NewProfilesFromDictionary to split Profiles with their own dictionaries` (`pprofile.NewProfilesFromDictionary`, `MergeTo` *reference-driven* ne copiant que les entrées référencées sans modifier le dictionnaire source).
3. **core#16303** (`d37397c8`) — `[pdata/pprofile] Keep the dictionary merge index alive across batch merges` (`pprofile.Merger`, adapté au modèle *reference-driven* et à `EnsureProfilesDictionaryZeroEntries`).
4. **core#16520** (`cb3a8275`) — `Fix profiles MergeSplit capacity calculation to account for dictionary size` (`xexporterhelper/profiles_batch.go`, prise en compte de la taille du dictionnaire et élagage des entrées non référencées par batch).

### `open-telemetry/opentelemetry-collector-contrib`
5. **contrib#51894** (`c8f1b168`) — `[processor/partitioning] Implement profiles partitioning` (`processor/partitioningprocessor`), câblé sur **`pprofile.NewProfilesFromDictionary`** dans `profiles.go` pour produire des dictionnaires compactés et sans entrées orphelines par partition, tout en conservant la télémétrie `Metadata.TelemetryBuilder` introduite en `v0.167.0`.

## Structure du dépôt

- `patches/core/*.patch` — Patches propres appliqués sur `opentelemetry-collector` `v0.167.0`.
- `patches/contrib/*.patch` — Patch propre appliqué sur `opentelemetry-collector-contrib` `v0.167.0` (`partitioningprocessor`).
- `config/config.yaml` — Configuration par défaut identique à l'image officielle `otel/opentelemetry-collector-contrib:0.167.0`.
- `scripts/prepare-sources.sh` — Clone `v0.167.0` et applique les patches.
- `scripts/test-unit.sh` — Exécute les tests unitaires Go (`pdata/pprofile`, `xexporterhelper`, `partitioningprocessor`).
- `scripts/build-binary.sh` — Génère `otelcol-contrib` complet via `ocb` (`v0.167.0`) avec `replaces` locaux (`GOMAXPROCS=2`, `GOGC=50`).
- `scripts/test-e2e-pyroscope.sh` — Validation `--version`, `validate --feature-gates=service.profilesSupport` (4 pipelines) et E2E Docker isolé contre `grafana/pyroscope:2.5.1`.
- `Dockerfile` — Build multi-stage `linux/amd64` basé sur `scratch` (utilisateur non-root `10001:10001`, `/otelcol-contrib`).
- `.github/workflows/build.yml` — Workflow GitHub Actions (`workflow_dispatch` + `pull_request`, `packages: write`).

## Utilisation locale

```bash
# 1. Préparer les sources patchées et exécuter les tests unitaires
./scripts/prepare-sources.sh _work
./scripts/test-unit.sh _work

# 2. Construire l'image Docker linux/amd64
docker build --platform linux/amd64 \
  --build-arg GOMAXPROCS=2 --build-arg GOGC=50 \
  -t ghcr.io/smehboub/otelcol-contrib:0.167.0-profile-tenant .

# 3. Valider la config 4 pipelines et exécuter le test E2E Pyroscope 2.5.1
./scripts/test-e2e-pyroscope.sh ghcr.io/smehboub/otelcol-contrib:0.167.0-profile-tenant
```
