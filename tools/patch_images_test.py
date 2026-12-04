#!/usr/bin/env python3
"""Tests for patch_images.py. Run: python3 -I tools/patch_images_test.py"""

import importlib.util
import pathlib
import tempfile
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "patch_images", pathlib.Path(__file__).resolve().parent / "patch_images.py"
)
patch_images = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(patch_images)

UPSTREAM = "us-central1-docker.pkg.dev/online-boutique-ci/microservices-demo"
PATCHED = "us-central1-docker.pkg.dev/example-project/fleet-scope"
DIGEST = "sha256:" + "ab" * 32
OTHER_DIGEST = "sha256:" + "cd" * 32
MANIFEST = """\
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {service}
spec:
  template:
    spec:
      initContainers:
      - name: wait
        image: busybox:1.38.0@sha256:{busybox}
      containers:
      - name: server
        image: {image}
        resources:
          limits:
            memory: 128Mi
"""


def manifest(service, image):
    return MANIFEST.format(service=service, image=image, busybox="12" * 32)


class PatchImagesTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = pathlib.Path(tmp.name)
        self.repo = self.root / "repo"
        self.pins_file = self.root / "pins.txt"

    def write_manifest(self, cluster, service, image=None):
        path = self.repo / "clusters" / cluster / "namespaces" / "online-boutique" / f"{service}.yaml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(manifest(service, image or f"{UPSTREAM}/{service}:v0.10.7"))
        return path

    def write_pins(self, text):
        self.pins_file.write_text(text)
        return self.pins_file

    def test_patches_every_cluster_and_only_the_pinned_service(self):
        ad = self.write_manifest("boutique-prod", "adservice")
        stg = self.write_manifest("boutique-stg", "adservice")
        frontend = self.write_manifest("boutique-prod", "frontend")
        pin = f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}"
        pins = patch_images.read_pins(self.write_pins(f"# comment\n\nadservice {pin}\n"))

        changed = patch_images.patch_repo(self.repo, pins)

        self.assertEqual(changed, [(ad, True), (stg, True)])
        for path in (ad, stg):
            self.assertEqual(path.read_text(), manifest("adservice", pin))
        self.assertEqual(frontend.read_text(), manifest("frontend", f"{UPSTREAM}/frontend:v0.10.7"))

    def test_second_run_changes_nothing(self):
        ad = self.write_manifest("boutique-prod", "adservice")
        pins = {"adservice": f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}"}
        patch_images.patch_repo(self.repo, pins)
        self.assertEqual(patch_images.patch_repo(self.repo, pins), [(ad, False)])

    def test_moves_an_older_patched_image_to_the_new_pin(self):
        ad = self.write_manifest("boutique-prod", "adservice", f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}")
        pin = f"{PATCHED}/adservice:v0.10.7-brotli2@{OTHER_DIGEST}"
        patch_images.patch_repo(self.repo, {"adservice": pin})
        self.assertEqual(ad.read_text(), manifest("adservice", pin))

    def test_missing_manifest_changes_nothing(self):
        ad = self.write_manifest("boutique-prod", "adservice")
        pins = {
            "adservice": f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}",
            "paymentservice": f"{PATCHED}/paymentservice:v0.10.7-brotli1@{DIGEST}",
        }
        with self.assertRaises(SystemExit):
            patch_images.patch_repo(self.repo, pins)
        self.assertEqual(ad.read_text(), manifest("adservice", f"{UPSTREAM}/adservice:v0.10.7"))

    def test_unexpected_manifest_is_refused_and_changes_nothing(self):
        ad = self.write_manifest("boutique-prod", "adservice")
        self.write_manifest("boutique-prod", "paymentservice", "example.com/other:v1")
        pins = {
            "adservice": f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}",
            "paymentservice": f"{PATCHED}/paymentservice:v0.10.7-brotli1@{DIGEST}",
        }
        with self.assertRaises(SystemExit):
            patch_images.patch_repo(self.repo, pins)
        self.assertEqual(ad.read_text(), manifest("adservice", f"{UPSTREAM}/adservice:v0.10.7"))

    def test_crlf_manifest_is_refused_not_rewritten(self):
        ad = self.write_manifest("boutique-prod", "adservice")
        crlf = ad.read_bytes().replace(b"\n", b"\r\n")
        ad.write_bytes(crlf)
        with self.assertRaises(SystemExit):
            patch_images.patch_repo(self.repo, {"adservice": f"{PATCHED}/adservice:v0.10.7-brotli1@{DIGEST}"})
        self.assertEqual(ad.read_bytes(), crlf)

    def test_pins_must_be_digest_pinned_and_match_the_service(self):
        for bad in (
            f"adservice {PATCHED}/adservice:v0.10.7-brotli1\n",  # tag only: movable
            f"adservice {PATCHED}/adservice@{DIGEST}\n",  # no tag
            f"adservice {PATCHED}/paymentservice:v0.10.7-brotli1@{DIGEST}\n",  # another service's image
            f"adservice {PATCHED}/adservice:v0.10.7-brotli1@sha256:abc\n",  # short digest
            "adservice\n",
            "# nothing built yet\n",
            f"adservice {PATCHED}/adservice:a@{DIGEST}\nadservice {PATCHED}/adservice:b@{DIGEST}\n",
        ):
            with self.subTest(bad=bad), self.assertRaises(SystemExit):
                patch_images.read_pins(self.write_pins(bad))

    def test_missing_pins_file_says_to_build(self):
        with self.assertRaises(SystemExit) as raised:
            patch_images.read_pins(self.root / "absent.txt")
        self.assertIn("boutique-images.sh build", str(raised.exception))


if __name__ == "__main__":
    unittest.main()
