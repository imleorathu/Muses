import argparse
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import prepare_update as updates


class PrepareUpdateTest(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.source = Path(root.name)
        self.args = argparse.Namespace(source=self.source, output=self.source / "out",
                                       minimum=0, critical=False, build_tools="36.0.0")
        self.item = {"outputFile": "app-release.apk", "filters": [],
                     "versionName": "1.2.3", "versionCode": 99}
        self.data = {"applicationId": updates.PACKAGE, "variantName": "release",
                     "elements": [self.item]}
        (self.source / "app-release.apk").write_bytes(b"test")

    def prepare(self):
        (self.source / "output-metadata.json").write_text(json.dumps(self.data))
        with patch.dict("os.environ", {"ANDROID_HOME": str(self.source)}):
            updates.prepare(self.args)

    def test_rejects_non_production_inputs(self):
        for version in ["1.2.3-rc1", "1.02.0", "v1.2.3", "1.2"]:
            self.item["versionName"] = version
            with self.assertRaises(ValueError):
                self.prepare()
        self.item["versionName"] = "1.2.3"
        self.data["variantName"] = "debug"
        with self.assertRaises(ValueError):
            self.prepare()
        self.assertFalse(self.args.output.exists())

    def test_refuses_foreign_certificate(self):
        with patch("subprocess.check_output", return_value="certificate SHA-256 digest: bad"):
            with self.assertRaisesRegex(ValueError, "signing identity"):
                self.prepare()
        self.assertFalse(self.args.output.exists())

    def test_signing_failure_leaves_no_publishable_directory(self):
        with patch.object(updates, "inspect_apk", return_value=["arm64-v8a"]), \
                patch("subprocess.run", side_effect=OSError("no signer")):
            with self.assertRaises(OSError):
                self.prepare()
        self.assertFalse(self.args.output.exists())

