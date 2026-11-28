import json
from pathlib import Path
import unittest

try:
    import yaml
except ImportError:  # pragma: no cover
    yaml = None

try:
    import jsonschema
except ImportError:  # pragma: no cover
    jsonschema = None

REPO_ROOT = Path(__file__).resolve().parent.parent.parent


class TestSchemasAndContracts(unittest.TestCase):
    def test_openapi_spec_exists_and_valid(self):
        openapi_file = REPO_ROOT / "packages" / "protocol" / "openapi.yaml"
        self.assertTrue(openapi_file.is_file(), "openapi.yaml must exist")
        text = openapi_file.read_text(encoding="utf-8")
        self.assertIn("openapi: 3.1.0", text)
        self.assertIn("version: 1.1.0", text)
        for path in [
            "/pairing/start:",
            "/session/heartbeat:",
            "/projects:",
            "/projects/{projectId}/preview3d:",
            "/projects/{projectId}/preview3d/metadata:",
            "/capture-sessions/{sessionId}/images:",
            "/transfers/{transferId}:",
            "/transfers/{transferId}/chunk:",
            "/transfers/{transferId}/complete:",
        ]:
            self.assertIn(path, text)
        for header in ["x-genie-upload-mode", "x-genie-image-metadata"]:
            self.assertIn(header, text)
        for schema_name in [
            "UploadImageMetadata",
            "PreviewEditState",
            "Preview3DMetadata",
            "PreviewEditPayload",
            "WorkspaceSnapshot",
            "WorkspaceCommand",
            "WorkspaceProjectsReply",
            "WorkspaceMediaListReply",
        ]:
            self.assertIn(schema_name, text)
        if yaml is not None:
            parsed = yaml.safe_load(text)
            self.assertEqual(parsed["info"]["version"], "1.1.0")
            self.assertIn("/projects/{projectId}/preview3d", parsed["paths"])
            self.assertIn("/transfers/{transferId}", parsed["paths"])
            schemas = parsed["components"]["schemas"]
            self.assertIn("Preview3DMetadata", schemas)
            ws_cmd_props = schemas["WorkspaceCommand"]["properties"]
            self.assertEqual(ws_cmd_props["length"]["maximum"], 24576)
            self.assertEqual(ws_cmd_props["sha256"]["pattern"], "^[a-f0-9]{64}$")
            for closed_name in ["PreviewEditState", "Preview3DMetadata", "PreviewEditPayload", "UploadImageMetadata"]:
                self.assertIs(schemas[closed_name].get("additionalProperties"), False, f"{closed_name} in openapi.yaml must disallow additionalProperties")

    def test_capture_schema_valid(self):
        schema_file = REPO_ROOT / "packages" / "protocol" / "schemas" / "capture.schema.json"
        self.assertTrue(schema_file.is_file())
        schema = json.loads(schema_file.read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "GenieCaptureSessionManifest")
        self.assertIn("frames", schema["properties"])
        self.assertIn("coordinateSystem", schema["properties"])
        frame_props = schema["properties"]["frames"]["items"]["properties"]
        for field in ["uploadMode", "originalResolution", "originalBytes", "encodedBytes", "exifBaked"]:
            self.assertIn(field, frame_props)

        if jsonschema is not None:
            legacy_manifest = {
                "schemaVersion": "1.0.0",
                "sessionId": "11111111-1111-4111-8111-111111111111",
                "mode": "manual",
                "device": {"model": "iPhone 16", "platform": "ios", "osVersion": "18.0"},
                "createdAt": "2026-11-26T21:00:00Z",
                "frames": [
                    {
                        "frameId": "f1",
                        "filename": "photo.jpg",
                        "timestampMs": 1700000000000,
                        "checksumSha256": "a" * 64,
                        "resolution": {"width": 1600, "height": 1200},
                    }
                ],
            }
            jsonschema.validate(instance=legacy_manifest, schema=schema)

            r4_manifest = {
                **legacy_manifest,
                "frames": [
                    {
                        **legacy_manifest["frames"][0],
                        "uploadMode": "compressed",
                        "originalResolution": {"width": 4032, "height": 3024},
                        "originalBytes": 4500000,
                        "encodedBytes": 245000,
                        "exifBaked": True,
                    }
                ],
            }
            jsonschema.validate(instance=r4_manifest, schema=schema)

            bad_manifest = {
                **legacy_manifest,
                "frames": [{**legacy_manifest["frames"][0], "uploadMode": "lossless_raw"}],
            }
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=bad_manifest, schema=schema)

    def test_workspace_schema_valid(self):
        schema_file = REPO_ROOT / "packages" / "protocol" / "schemas" / "workspace.schema.json"
        self.assertTrue(schema_file.is_file(), "workspace.schema.json must exist")
        schema = json.loads(schema_file.read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "GenieWorkspaceSnapshot")
        for definition in [
            "PreviewEditState",
            "Preview3DMetadata",
            "PreviewEditPayload",
            "WorkspaceCommand",
            "WorkspaceProjectsReply",
            "WorkspaceMediaListReply",
            "UploadImageMetadata",
        ]:
            self.assertIn(definition, schema["$defs"])

        if jsonschema is not None:
            valid_snapshot = {
                "protocol": 1,
                "revision": "epoch:12",
                "project": "Car",
                "mode": "Image to 3D",
                "stage": "Result",
                "prompt": "",
                "inputs": [{"id": "in1", "name": "car.jpg", "selected": True, "role": "result", "order": 0}],
                "fields": [],
                "actions": [{"id": "preview_edit", "label": "Edit preview", "enabled": True}],
                "notice": "",
                "busy": False,
                "preview3d": {
                    "id": "mesh_v1",
                    "revision": 12,
                    "sha256": "b" * 64,
                    "size": 1420512,
                    "triangles": 18400,
                    "format": "glb",
                    "maxEdgePx": 1024,
                    "editState": {
                        "pitchDeg": 0,
                        "yawDeg": 90,
                        "rollDeg": 0,
                        "autoLeveled": False,
                        "textures": True,
                        "wireframe": False,
                        "spin": False,
                        "lighting": "studio",
                        "materialPreset": "original",
                        "tintHex": None,
                    },
                },
            }
            jsonschema.validate(instance=valid_snapshot, schema=schema)

            oversized = json.loads(json.dumps(valid_snapshot))
            oversized["preview3d"]["size"] = 3670017
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=oversized, schema=schema)

            bad_lighting = json.loads(json.dumps(valid_snapshot))
            bad_lighting["preview3d"]["editState"]["lighting"] = "disco"
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=bad_lighting, schema=schema)

            edit_schema = {"$schema": schema["$schema"], "$defs": schema["$defs"], "$ref": "#/$defs/PreviewEditPayload"}
            jsonschema.validate(instance={"op": "rotate_x", "degrees": -90}, schema=edit_schema)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance={"op": "rotate_x"}, schema=edit_schema)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance={"op": "auto_level", "unexpectedEvilKey": "payload"}, schema=edit_schema)

            edit_state_schema = {"$schema": schema["$schema"], "$defs": schema["$defs"], "$ref": "#/$defs/PreviewEditState"}
            bad_edit_state = dict(valid_snapshot["preview3d"]["editState"], unexpectedEvilKey=True)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=bad_edit_state, schema=edit_state_schema)
            out_of_range_state = dict(valid_snapshot["preview3d"]["editState"], pitchDeg=999)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=out_of_range_state, schema=edit_state_schema)

            preview_meta_schema = {"$schema": schema["$schema"], "$defs": schema["$defs"], "$ref": "#/$defs/Preview3DMetadata"}
            bad_preview_meta = dict(valid_snapshot["preview3d"], unexpectedEvilKey=1)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance=bad_preview_meta, schema=preview_meta_schema)

            upload_meta_schema = {"$schema": schema["$schema"], "$defs": schema["$defs"], "$ref": "#/$defs/UploadImageMetadata"}
            jsonschema.validate(instance={"uploadMode": "compressed", "originalWidth": 4000, "exifBaked": True}, schema=upload_meta_schema)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(instance={"uploadMode": "compressed", "unexpectedEvilKey": 123}, schema=upload_meta_schema)

    def test_pairing_schema_valid(self):
        schema_file = REPO_ROOT / "packages" / "protocol" / "schemas" / "pairing.schema.json"
        self.assertTrue(schema_file.is_file())
        schema = json.loads(schema_file.read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "GeniePairingPayload")
        self.assertIn("fingerprint", schema["properties"])
        self.assertIn("endpoint", schema["properties"])


if __name__ == "__main__":
    unittest.main()
