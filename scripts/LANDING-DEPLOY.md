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

## Merchant pages (local preparation; publishing is opt-in)

The default build removes legal drafts from the temporary Pages artifact. To opt in,
after reviewing the tariff/terms and approving public disclosure, create repository
Actions secrets FOCUSELLE_SELLER_INN, FOCUSELLE_SELLER_NAME, FOCUSELLE_SELLER_EMAIL
and, if approved, FOCUSELLE_SELLER_PHONE, then set Actions variable
FOCUSELLE_PUBLISH_MERCHANT=1. These values become public in the deployed pages;
they are not committed. Never use payment API keys here.

Both workflows first verify signed source and immutable binaries. The explicitly
approved post-verification step only substitutes escaped merchant fields in two
signed templates and inserts fixed footer links. With missing values the workflow
fails before Pages upload. Tests run on disposable copies with generated fixture
values. No checkout is enabled through this workflow. Actual terms/receipt/privacy
review and live merchant/recurring permission must be complete before accepting
money; deploy repository workflow changes only through the usual release gates.
