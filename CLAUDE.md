# CLAUDE.md — Kestrel

**Kestrel** — a Flutter Reticulum/LXMF client (Android, iOS, Windows, macOS, Linux) plus the optional `kestrel-bridge` sidecar for MeshChatX (a separate Docker container, not a plugin — see PLAN §2).
Full plan and phase status: [docs/PLAN.md](docs/PLAN.md). **Read it at the start of every session.**

## Roles (mandatory)
- **Claude does the work itself** (owner decision 2026-12-02, no subagents): code, tests, review, merging,
  `docs/PLAN.md` upkeep, versions, changelogs and releases.
- After each step: check the diff and the tests, then update the status in `docs/PLAN.md`.

## Repository — PUBLIC
`github.com/ostapyrih/kestrel` (public). Therefore:
- **Never commit:** identity private keys, keystores, `.p12`/provisioning profiles, tokens,
  SSH users and server paths, IFAC passwords, hashes/public keys from the real network's whitelist,
  contents of the server's Reticulum configs, DB dumps, personal messages.
- Reconnaissance reports with internal server details live in `docs/private/` (in `.gitignore`).
- CI secrets only in GitHub Actions Secrets. The bridge config with the real whitelist and the MeshChatX login lives only on the server;
  the repo contains `config.example.toml` with fake values.
- Public addresses that may be mentioned: `rns.ostapyrih.com:4242` (Reticulum TCP entry point).
- Before every push: review `git diff --cached` for secrets.

## Structure (monorepo)
```
app/       Flutter app (lib/node, lib/group, lib/lora, lib/nomadnet, lib/bridge, lib/storage, lib/screens, lib/theme)
bridge/    kestrel-bridge sidecar (Python): Dockerfile, kestrel_bridge/, tests/, config.example.toml
packages/reticulum/    pure-Dart RNS + LXMF + NomadNet + RNode, published to pub.dev as `reticulum`
                       (version = the Python RNS release it implements, e.g. 1.6.2; own fixes 1.6.2+1)
packages/kestrel_core/ device group (pairing, election, sync, backfill) + bridge vault crypto (not published)
tools/     golden-vector generators (Python RNS/LXMF → JSON for Dart tests)
docs/      PLAN.md, device-sync.md, bridge-protocol.md, edge-cases.md, design/ (mockups); docs/private/ is not in git
.github/   workflows, release-please config
```

## Conventions
- **Conventional Commits** are mandatory (`feat(app):`, `fix(bridge):`, `docs:`, `ci:`, `chore:`;
  `!` or `BREAKING CHANGE:` for breaking changes). The automatic changelog is built from them.
- Scopes: `app`, `bridge`, `rns`, `lxmf`, `core`, `ci`, `docs`.
- Changes to the bridge protocol → update `docs/bridge-protocol.md` and bump `protocol_version`,
  because the app and the bridge must check compatibility.
- Branches: `main` is always green; work happens in `feat/...`, `fix/...`; PRs come with a description.
- Commits end with a `Co-Authored-By` line attributing Claude.
- All repo-facing text (docs, README, changelogs, release notes, PR/issue text, commit messages) is written in English. App UI strings are localized (Ukrainian default, English fallback).

## App design
- Use the matching mockups in [docs/design/](docs/design/) as the reference for every app UI change.
  Follow [docs/redesign.md](docs/redesign.md) for shared widgets, theme tokens, localization,
  and phone and desktop layouts.
- When implementing a feature marked "Soon", follow the mockups for its active state and how
  users reach it. Check the result against the relevant phone and desktop mockups.

## Versions, changelog, releases
- **release-please** (manifest, monorepo): two components with independent versions and tags:
  - `app` → tag `app-vX.Y.Z`, version in `app/pubspec.yaml` (`X.Y.Z+build`), `app/CHANGELOG.md`
  - `bridge` → tag `bridge-vX.Y.Z`, version in `bridge/pyproject.toml`, `bridge/CHANGELOG.md`
- `packages/reticulum` is **not** managed by release-please: its version is the Python RNS release it
  implements (`1.6.2`; own fixes between RNS releases `1.6.2+1`, ...). Bump `pubspec.yaml` and
  `CHANGELOG.md` by hand when following a new RNS/LXMF release, then push tag `reticulum-v<version>`;
  `publish-reticulum.yml` publishes it to pub.dev. `tools/requirements.txt` pins the same RNS/LXMF.
- SemVer; `0.x` until the protocol is stable.
- **Never release `1.0.0` (app or bridge) without the owner's explicit approval.** Before 1.0.0 there is a long testing period.
- Release pace: batch merged work into fewer releases and leave the owner time to test; merge the release-please PR only when the owner asks or after a batch worth testing.
- Process: merges to `main` → release-please opens a Release PR → the orchestrator reviews the changelog
  (hand-writes a human-readable summary on top if needed) → merge → tag + GitHub Release →
  the workflow builds the artifacts and attaches them to the release.
- Release notes are structured as: a short human-language summary, sections *Features / Bug Fixes /
  Breaking changes / Compatibility* (minimum bridge ↔ app version, `protocol_version`), artifacts with SHA256.

## CI (GitHub Actions)
- `ci.yml` (PR + push): `flutter analyze`, `flutter test`, `python -m unittest` for the bridge,
  golden-vector check.
- `release.yml` (on `app-v*` tags): Android APK + AAB; iOS IPA.
  - Android: signed with the release keystore from secrets (`ANDROID_KEYSTORE_B64`, `ANDROID_KEY_ALIAS`,
    `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`). Without secrets the build is unsigned and marked as such.
  - iOS: on `macos-latest`. Without Apple certificates — `--no-codesign`, unsigned `.ipa`
    (for sideloading / AltStore). Once an Apple Developer account exists — signing and TestFlight secrets.
  - Microsoft Store (`msstore` job): x64 + ARM64 MSIX bundled into a `.msixupload`, attached to the release.
- **Channels: every app release is a beta** (GitHub pre-release, Snap `beta`; not in the MS Store, the
  stable AltStore source, Obtainium defaults or the stable in-app updater). `promote-app.yml`
  (workflow_dispatch, `tag`) makes a tested release stable: un-pre-releases it (latest), releases the
  same Snap revision to `stable`, submits the `.msixupload` to the MS Store (secrets `MSSTORE_TENANT_ID`,
  `MSSTORE_SELLER_ID`, `MSSTORE_CLIENT_ID`, `MSSTORE_CLIENT_SECRET`; without them upload by hand) and
  regenerates the AltStore sources (`altstore.json` stable, `altstore-beta.json` with betas).
  Promote only when the owner says a release is tested.
- `release-bridge.yml` (on `bridge-v*` tags): Docker image `ghcr.io/ostapyrih/kestrel-bridge:<version>` + `:latest` (linux/amd64, arm64), SBOM, digest in the release notes.

## Environment
- Development: Windows (`D:\kestrel`), Flutter installed locally. `flutter test` on Windows needs the Visual Studio C++ toolchain (desktop plugins build native code); otherwise rely on CI.
- iOS builds locally — on a Mac (x86_64); otherwise via CI.
- The MeshChatX image on the server stays `latest-extra` (user's decision): the bridge checks the MeshChatX version at startup, and CI has API contract tests.
- Server: MeshChatX in Docker on `amd1` (SSH access, details not in the repo). Any change on the server
  (bridge deploy, compose changes, container restarts) — only after an explicit "yes" from the user.
