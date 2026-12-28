import importlib.util
import pathlib
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("focuselle_accounts", pathlib.Path(__file__).resolve().parents[1] / "account-service/server.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class AccountServiceTests(unittest.TestCase):
    def test_registration_login_isolation_expiry_and_persistence(self):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "accounts.sqlite"
            now = [1000]
            accounts = module.Accounts(path, now=lambda: now[0])
            creds = {"username": "tester_one", "password": "temporary-test-password"}
            status, first = accounts.authenticate(creds, register=True)
            self.assertEqual(status, 201)
            self.assertEqual(accounts.authenticate(creds, register=True)[0], 409)
            self.assertEqual(accounts.authenticate({**creds, "password": "wrong-test-password"})[0], 401)
            self.assertEqual(accounts.authenticate({**creds, "username": "absent_user"})[0], 401)
            with self.assertRaises(ValueError):
                accounts.authenticate({"username": "a", "password": "short"}, register=True)
            status, second = accounts.authenticate({"username": "tester_two", "password": "temporary-test-password"}, register=True)
            self.assertEqual(status, 201)
            self.assertNotEqual(first["account"]["id"], second["account"]["id"])
            self.assertEqual(accounts.profile(first["token"])[1], first["account"])
            self.assertEqual(accounts.profile(second["token"])[1], second["account"])
            salt1, hash1 = accounts.db.execute("SELECT salt,password_hash FROM accounts WHERE username='tester_one'").fetchone()
            salt2, hash2 = accounts.db.execute("SELECT salt,password_hash FROM accounts WHERE username='tester_two'").fetchone()
            self.assertNotEqual(salt1, salt2)
            self.assertNotEqual(hash1, hash2)
            self.assertNotEqual(hash1, creds["password"].encode())
            stored_tokens = {r[0] for r in accounts.db.execute("SELECT token_hash FROM sessions")}
            self.assertIn(module.digest(first["token"]), stored_tokens)
            self.assertNotIn(first["token"].encode(), stored_tokens)
            accounts.db.close()
            accounts = module.Accounts(path, now=lambda: now[0])
            self.assertEqual(accounts.profile(first["token"])[0], 200)
            status, logged = accounts.authenticate(creds)
            self.assertEqual(status, 200)
            self.assertNotEqual(first["token"], logged["token"])
            self.assertEqual(first["account"], logged["account"])
            self.assertEqual(accounts.logout(first["token"])[0], 200)
            self.assertEqual(accounts.profile(first["token"])[0], 401)
            self.assertEqual(accounts.profile(second["token"])[0], 200)
            self.assertEqual(accounts.profile(logged["token"])[0], 200)
            now[0] += module.SESSION_SECONDS
            self.assertEqual(accounts.profile(second["token"])[0], 401)
            accounts.db.close()


if __name__ == "__main__":
    unittest.main()
