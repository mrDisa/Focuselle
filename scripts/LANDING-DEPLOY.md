# Site-only deployments

The existing native release workflow is unchanged. For a landing-only edit,
use the owner Mac to test the page and commit the static files. The verifier
accepts only landing source/assets, this dedicated workflow, and its tests and
preview generator; native, PWA, feed and release pipeline changes require a
new normal Mac release. The site source is signed separately using the
existing Ed25519 tool (domain `Focuselle landing attestation v1`). No private
key leaves the Mac. The signature and manifest are committed as a second
commit; they bind the original release tag/commit, the new site source commit,
and every tracked site's file hash and length.

On main, dispatch `deploy-landing.yml`. It verifies the new site signature,
then verifies the original release's exact tag, Mac attestation, appcast and
all six release assets in a separate checkout. It reconstructs the exact
published PWA and release metadata from the release source, not the current
site branch. The existing Sparkle ZIP and DMG are never re-uploaded or replaced.
