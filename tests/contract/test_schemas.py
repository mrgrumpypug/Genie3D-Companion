import json
from pathlib import Path
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent.parent

class TestSchemasAndContracts(unittest.TestCase):
    def test_openapi_spec_exists_and_valid(self):
        openapi_file = REPO_ROOT / "packages" / "protocol" / "openapi.yaml"
        self.assertTrue(openapi_file.is_file(), "openapi.yaml must exist")
        text = openapi_file.read_text(encoding="utf-8")
        self.assertIn("openapi: 3.1.0", text)
        self.assertIn("/pairing/start:", text)
        self.assertIn("/session/heartbeat:", text)
        self.assertIn("/capture-sessions/{sessionId}/images:", text)
        self.assertIn("/transfers/{transferId}/chunk:", text)
        self.assertIn("/transfers/{transferId}/complete:", text)

    def test_capture_schema_valid(self):
        schema_file = REPO_ROOT / "packages" / "protocol" / "schemas" / "capture.schema.json"
        self.assertTrue(schema_file.is_file())
        schema = json.loads(schema_file.read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "GenieCaptureSessionManifest")
        self.assertIn("frames", schema["properties"])
        self.assertIn("coordinateSystem", schema["properties"])

    def test_pairing_schema_valid(self):
        schema_file = REPO_ROOT / "packages" / "protocol" / "schemas" / "pairing.schema.json"
        self.assertTrue(schema_file.is_file())
        schema = json.loads(schema_file.read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "GeniePairingPayload")
        self.assertIn("fingerprint", schema["properties"])
        self.assertIn("endpoint", schema["properties"])

if __name__ == "__main__":
    unittest.main()
