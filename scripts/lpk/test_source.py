import io
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

from source import build_catalog, package_icon


def make_zip(name, data):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as archive:
        archive.writestr(name, data)
    return output.getvalue()


class PackageIconTests(unittest.TestCase):
    def test_legacy_zip(self):
        self.assertEqual(package_icon(io.BytesIO(make_zip("icon.png", b"legacy"))), b"legacy")

    def test_tar_with_embedded_zip(self):
        package = io.BytesIO()
        with tarfile.open(fileobj=package, mode="w") as archive:
            for name, data in [("icon.png", b"outer icon"), ("plugin.zip", make_zip("manifest.json", b"{}"))]:
                member = tarfile.TarInfo(name)
                member.size = len(data)
                archive.addfile(member, io.BytesIO(data))
        self.assertTrue(zipfile.is_zipfile(package))  # The embedded ZIP is visible from the end.
        self.assertEqual(package_icon(package), b"outer icon")

    def test_personal_catalog_allows_empty_apps_and_sets_source_url(self):
        targets = {
            "pub": {"id": 1, "package": "com.example.pub"},
            "priv": {"id": 2, "package": "com.example.priv", "visibility": "personal"},
        }
        with tempfile.TemporaryDirectory() as tmp:
            catalog = build_catalog(
                "https://example.test/lazycat",
                [],
                Path(tmp) / "icons",
                targets=targets,
                visibility="personal",
                filename="personal.json",
                title="Personal Source",
            )
            self.assertEqual(catalog["apps"], [])
            self.assertEqual(catalog["site"]["title"], "Personal Source")
            self.assertEqual(catalog["site"]["sourceUrl"], "https://example.test/lazycat/source/v2/personal.json")
