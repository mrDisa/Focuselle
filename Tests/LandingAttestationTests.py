import importlib.util
import pathlib
import unittest

root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('landing_attestation',root/'scripts/landing-attestation.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

class LandingAttestationTests(unittest.TestCase):
    def test_allowed_landing_files(self):
        m.changes_ok({'landing/dist/index.html','landing/dist/style.css','landing/dist/assets/showcase-today.png','scripts/preview-landing.swift','landing/dist/requisites.html','landing/dist/subscription.html','scripts/render-merchant-page.py','Tests/MerchantPageTests.py'})
    def test_native_pwa_appcast_release_workflow_and_packages_rejected(self):
        for path in ('Focuselle/Info.plist','Focuselle/Models/AppState.swift','landing/dist/appcast.xml','pwa/app.js','landing/dist/mobile/app.js','landing/dist/downloads/Focuselle.dmg','landing/dist/release.json','.github/workflows/deploy-pages.yml','scripts/release-attestation.py','account-service/telegram-broker/handler.mjs','landing/dist/assets/evil.js'):
            with self.subTest(path=path),self.assertRaises(ValueError): m.changes_ok({path})
    def test_distinct_signature_domain(self):
        self.assertNotEqual(m.DOMAIN,m.release.DOMAIN)
        self.assertTrue(m.signed_bytes({'foo':1}).startswith(m.DOMAIN))
    def test_paths_after_attested_source(self):
        m.final_manifest_only({m.MANIFEST,m.SIGNATURE})
        for paths in ({m.MANIFEST},{m.MANIFEST,m.SIGNATURE,'landing/dist/index.html'},set()):
            with self.assertRaises(ValueError): m.final_manifest_only(paths)

if __name__=='__main__':unittest.main()
