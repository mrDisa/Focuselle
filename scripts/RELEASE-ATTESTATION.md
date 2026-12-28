# Attested Focuselle release and Pages deployment

The owner signs releases locally on an Apple Silicon Mac. GitHub never receives
the private Ed25519 seed, Keychain material, or a signing secret. The Linux Pages
workflow does **not** substitute a Linux app build for native macOS verification:
it verifies a domain-separated statement signed by the owner after the full
Mac gate. The separate manual `verify-macos-release.yml` is an additional
independent verification when a macOS runner becomes available; it has no Pages
permission or deployment step.

## Owner release sequence

1. Finalize the intended version/build, notes, installer link, app source and icon.
   Prepare the official checksum-verified Sparkle SDK and package the locally
   signed DMG and ZIP using the existing release packaging scripts. The new
   appcast entry must be produced by `package-update.sh` (it refuses replacement
   and downgrades). Existing signed release assets must never be replaced.
2. Commit every intended release source, final appcast, and landing change,
   including the new account sync tests and these workflow scripts. Push the exact
   commit to `main`. Do not publish from an uncommitted source tree. The
   publisher refuses dirty/untracked source, an existing release or tag, and a
   different remote main SHA.
3. On the owner Mac from that exact checkout:

   ```bash
   export GITHUB_REPOSITORY=mrDisa/Focuselle
   export GITHUB_SHA="$(git rev-parse HEAD)"
   ./scripts/publish-github-release.sh
   ```

   It runs the **complete** existing native suite (`FOCUS_TEST_NETWORK=1`,
   including local HTTP Sparkle discovery), account sync suite, attack/negative
   verifier tests, actual disk-image verification, mount, app metadata/icon,
   arm64 architecture, strict code signatures, signed Sparkle update signature,
   ZIP checksum and extracted app verification. If any gate fails it stops
   before release creation; run with permission for local loopback and disk-image
   mounting when required. An older Mac checkout without the account-sync suite
   deliberately cannot attest.

   Only after the gate it signs the exact JSON with `update-signing.sh` on a
   temporary file consisting of UTF-8 bytes **Focuselle release attestation v1**,
   one NUL byte, and exact canonical JSON. The signature is detached canonical
   base64 (64 bytes). The raw domain-separated file is not published.

   The six release assets include DMG, ZIP, both checksum files,
   `Focuselle-<version>-arm64.attestation.json` and
   `Focuselle-<version>-arm64.attestation.sig`. The attestation binds repository,
   tag, exact source commit, version, build, architecture, bundle ID, Mac gate
   flags, binary byte counts/hashes, Sparkle signature/feed, appcast hash, and
   landing download/hash. It is not a notarization certificate.

4. The publisher downloads and verifies every exact newly published release asset
   before dispatching `deploy-pages.yml --ref main`. Linux resolves exact tag
   (including annotated tag peeling), requires current checkout SHA, downloads
   exact asset IDs, verifies signed attestation via the plist's SUPublicEDKey
   converted to RFC 8410 Ed25519 SPKI and OpenSSL, independently verifies Sparkle
   ZIP signature, checks SHA-256 files/download sizes (and GitHub digests when
   published), confirms appcast/landing and ZIP plist metadata and rechecks
   asset IDs and tag. Only then can it install the verified assets, package/test
   PWA and deploy Pages. Missing/extra/replaced assets or a moved main/tag fail
   closed; dispatch should be from main still at the release source. This
   deliberately disallows unrelated Pages-only rebuilds from newer commits.

GitHub may expose a repository immutable-release feature. This script refuses
any pre-existing release/tag and verifies bytes cryptographically regardless of
that setting. Enabling GitHub immutable releases is recommended for additional
server-side protection. Do not repair a partial publication by deleting or
replacing assets/tag; investigate and publish a new version/build if needed.
If main moved before the workflow dispatch, keep existing public Pages unchanged
and resolve the exact-source deployment rather than bypassing the gate.

## Public verifier testing

```bash
python3 Tests/ReleaseAttestationTests.py
python3 Tests/UpdatePackagingTests.py
python3 scripts/package-pwa.py
```

These tests use generated disposable Ed25519 keys, test-only fake assets,
fixture tag/commit, and simulated GitHub responses. The Mac-only interoperability
test invokes the existing owner-key CLI with an explicitly isolated synthetic seed.
They do not access the real Keychain, GitHub or production release files. Linux uses
OpenSSL 3's Ed25519 one-shot `pkeyutl -verify -rawin`; on Apple Silicon the verifier
prefers an installed Homebrew OpenSSL 3. `FOCUSELLE_OPENSSL` can specify an absolute
trusted OpenSSL binary for local testing.
