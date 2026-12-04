# Release Planning

This directory contains the metadata used to calculate module-scoped release plans.

## Files

- `manifest.json`: source of truth for module versions, internal dependencies and release policy.

## Current scope

The release planner currently:

- detects which modules changed between two Git refs
- classifies the change as `none`, `patch`, `minor` or `major`
- propagates dependency-driven releases as `patch`
- generates a release plan and per-module changelog artifacts
- validates target versions against Maven Central before publish
- applies the resulting version plan to module `pom.xml` files
- updates the internal version catalog in `ether-parent`
- is consumed by the GitHub Actions publish workflow to deploy to Maven Central in manifest order

## Notes

- `manifest.json` is the source of truth for module ordering, internal dependencies and release propagation.
- The hub uses `independent` versioning, but the manifest can still be aligned intentionally to start a new major line across many modules.
- Development should stay on `*-SNAPSHOT`; the release plan removes `SNAPSHOT` only for the version being published.

## Automatic publishing from source repository releases

`source-candidates.json` is the registry for the artifact intake pipeline. Each
registered source repository calls the reusable workflow
`.github/workflows/build-central-candidate.yml` from its `main` branch. The
workflow verifies the project with Java 25, derives the next version from
Conventional Commits since the last release tag, builds the Maven Central bundle
without uploading it, and publishes that bundle as a prerelease asset with a
GitHub build provenance attestation.

The hub polls every ten minutes. It selects the oldest eligible version whose
coordinates are not yet present in Central, verifies the SHA-256 and GitHub
attestation, signs every Maven artifact with the hub key, then uploads with
`publishingType=AUTOMATIC`. It creates a `central-published-<module>-v<version>`
GitHub Release with a JSON receipt after Central reports `PUBLISHED`. This
receipt is the durable audit record; the workflow does not open a PR for every
release.

In `source-candidates.json`, `currentVersion` is the bootstrap floor used when
Central has no version metadata. The hub reads Central metadata after that, so
the field does not need to be advanced for every release. `enabled: false`
temporarily removes a source from automatic intake without deleting its
configuration.

The publisher uses these hub Actions secrets:

- `GPG_PRIVATE_KEY_B64` and `MAVEN_GPG_PASSPHRASE` for Maven artifact signing.
- `OSSRH_USERNAME` and `OSSRH_PASSWORD` for the Central Portal user-token pair
  (the names are retained for compatibility with the existing hub secrets).

The initial rollout is the `ether-logging-core` canary. Its intake remains
disabled until the release candidate and hub changes have passed review. Add the
reusable caller to another source repository only after its POM can build on
Java 25 against a published parent and its `initial-version` matches Maven
Central.
