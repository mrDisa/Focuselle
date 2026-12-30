import importlib.util
import pathlib
import tempfile
import unittest
import shutil
root=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location("merchant",root/"scripts/render-merchant-page.py")
merchant=importlib.util.module_from_spec(spec);spec.loader.exec_module(merchant)

def sample_inn():
    digits=[1,2,3,4,5,6,7,8,9,0]
    digits.append(sum(x*y for x,y in zip(digits,[7,2,4,10,3,5,9,4,6,8]))%11%10)
    digits.append(sum(x*y for x,y in zip(digits,[3,7,2,4,10,3,5,9,4,6,8]))%11%10)
    return "".join(map(str,digits))

class MerchantPageTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.dist=pathlib.Path(self.temp.name)
        for file in ("index.html",*merchant.PAGES):
            shutil.copyfile(root/"landing/dist"/file,self.dist/file)
        (self.dist/"appcast.xml").write_text("unchanged")
        self.env={"FOCUSELLE_PUBLISH_MERCHANT":"1","FOCUSELLE_SELLER_NAME":"Тестовый Продавец","FOCUSELLE_SELLER_INN":sample_inn(),"FOCUSELLE_SELLER_EMAIL":"example@example.invalid"}
    def tearDown(self): self.temp.cleanup()
    def test_explicit_and_scoped(self):
        original=(self.dist/"index.html").read_text()
        self.assertTrue(merchant.render(self.dist,self.env))
        self.assertEqual((self.dist/"index.html").read_text(),original.replace(merchant.MARKER,merchant.LINKS))
        self.assertEqual((self.dist/"appcast.xml").read_text(),"unchanged")
        for file in merchant.PAGES:
            result=(self.dist/file).read_text()
            self.assertNotIn("{{SELLER_",result)
            self.assertIn(self.env["FOCUSELLE_SELLER_EMAIL"],result)
        self.assertIn(sample_inn(),(self.dist/"requisites.html").read_text())
        self.assertNotIn(sample_inn(),(self.dist/"index.html").read_text())
    def test_default_no_public_draft(self):
        self.assertFalse(merchant.render(self.dist,{}))
        for file in merchant.PAGES: self.assertFalse((self.dist/file).exists())
        self.assertNotIn(merchant.LINKS,(self.dist/"index.html").read_text())
    def test_invalid_fails_without_mutating(self):
        for name,val in [("FOCUSELLE_SELLER_INN","123"),("FOCUSELLE_SELLER_NAME","<script>"),("FOCUSELLE_SELLER_EMAIL","x\" onclick=\"y"),("FOCUSELLE_SELLER_PHONE","<bad>")]:
            before={p:p.read_bytes() for p in self.dist.iterdir()}
            with self.assertRaises(ValueError):merchant.render(self.dist,{**self.env,name:val})
            self.assertEqual(before,{p:p.read_bytes() for p in self.dist.iterdir()})
    def test_missing_field(self):
        del self.env["FOCUSELLE_SELLER_EMAIL"]
        with self.assertRaises(ValueError):merchant.render(self.dist,self.env)
if __name__=="__main__": unittest.main()
