#!/usr/bin/env python3
"""Tests for clusterip_frontends.py. Run: python3 -I tools/clusterip_frontends_test.py"""

import importlib.util
import pathlib
import tempfile
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "clusterip_frontends",
    pathlib.Path(__file__).resolve().parent / "clusterip_frontends.py",
)
clusterip_frontends = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(clusterip_frontends)

BOUTIQUE_DEPLOY = """\
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: online-boutique
  name: frontend
  labels:
    app: frontend
spec:
  replicas: 3
"""

BOUTIQUE_SVC_CLUSTERIP = """\
apiVersion: v1
kind: Service
metadata:
  namespace: online-boutique
  name: frontend
  labels:
    app: frontend
spec:
  type: ClusterIP
  selector:
    app: frontend
  ports:
  - name: http
    port: 80
    targetPort: 8080
"""

BOUTIQUE_SVC_EXTERNAL = """\
apiVersion: v1
kind: Service
metadata:
  namespace: online-boutique
  name: frontend-external
  labels:
    app: frontend
spec:
  type: LoadBalancer
  selector:
    app: frontend
  ports:
  - name: http
    port: 80
    targetPort: 8080
"""

BOUTIQUE_SA = """\
apiVersion: v1
kind: ServiceAccount
metadata:
  namespace: online-boutique
  name: frontend
"""

BANK_SVC_TEMPLATE = """\
apiVersion: v1
kind: Service
metadata:
  namespace: bank-of-anthos
  labels:
    application: bank-of-anthos
  name: frontend
spec:
  ports:
    - name: http
      port: 80
      targetPort: 8080
  selector:
    app: frontend
  type: {svc_type}
"""

BANK_DEPLOY = """\
apiVersion: apps/v1
kind: Deployment
metadata:
  namespace: bank-of-anthos
  name: frontend
spec:
  selector:
    matchLabels:
      app: frontend
"""


def boutique_manifest(include_external=True):
    docs = [BOUTIQUE_DEPLOY, BOUTIQUE_SVC_CLUSTERIP]
    if include_external:
        docs.append(BOUTIQUE_SVC_EXTERNAL)
    docs.append(BOUTIQUE_SA)
    return "---\n".join(docs)


def bank_manifest(svc_type="LoadBalancer"):
    return "---\n".join([BANK_SVC_TEMPLATE.format(svc_type=svc_type), BANK_DEPLOY])


class ClusterIPFrontendsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = pathlib.Path(tmp.name) / "repo"
        self.repo.mkdir()

    def write_boutique(self, cluster, content=None):
        path = self.repo / "clusters" / cluster / "namespaces" / "online-boutique" / "frontend.yaml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(boutique_manifest() if content is None else content)
        return path

    def write_bank(self, cluster, content=None):
        path = self.repo / "clusters" / cluster / "namespaces" / "bank-of-anthos" / "frontend.yaml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(bank_manifest() if content is None else content)
        return path

    def test_patches_prod_boutique_and_bank(self):
        boutique = self.write_boutique("boutique-prod")
        bank = self.write_bank("bank-prod")

        result = clusterip_frontends.patch_repo(self.repo)

        self.assertEqual(result, [(boutique, True), (bank, True)])
        self.assertEqual(boutique.read_text(), boutique_manifest(include_external=False))
        self.assertEqual(bank.read_text(), bank_manifest(svc_type="ClusterIP"))

    def test_patches_staging_without_bank(self):
        stg = self.write_boutique("boutique-stg")

        result = clusterip_frontends.patch_repo(self.repo)

        self.assertEqual(result, [(stg, True)])
        self.assertEqual(stg.read_text(), boutique_manifest(include_external=False))

    def test_second_run_is_idempotent(self):
        boutique = self.write_boutique("boutique-prod")
        bank = self.write_bank("bank-prod")

        clusterip_frontends.patch_repo(self.repo)
        self.assertEqual(
            clusterip_frontends.patch_repo(self.repo),
            [(boutique, False), (bank, False)],
        )
        self.assertEqual(boutique.read_text(), boutique_manifest(include_external=False))
        self.assertEqual(bank.read_text(), bank_manifest(svc_type="ClusterIP"))

    def test_empty_repo_is_refused(self):
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_malformed_bank_leaves_boutique_untouched(self):
        boutique = self.write_boutique("boutique-prod")
        bank = self.write_bank("bank-prod", bank_manifest(svc_type="NodePort"))

        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

        self.assertEqual(boutique.read_text(), boutique_manifest(include_external=True))
        self.assertEqual(bank.read_text(), bank_manifest(svc_type="NodePort"))

    def test_boutique_without_clusterip_frontend_service_is_refused(self):
        bad = "---\n".join([BOUTIQUE_DEPLOY, BOUTIQUE_SVC_EXTERNAL, BOUTIQUE_SA])
        self.write_boutique("boutique-prod", bad)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_boutique_frontend_service_not_clusterip_is_refused(self):
        bad_svc = BOUTIQUE_SVC_CLUSTERIP.replace("type: ClusterIP", "type: LoadBalancer")
        bad = "---\n".join([BOUTIQUE_DEPLOY, bad_svc, BOUTIQUE_SVC_EXTERNAL, BOUTIQUE_SA])
        self.write_boutique("boutique-prod", bad)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_boutique_frontend_external_unexpected_type_is_refused(self):
        bad_ext = BOUTIQUE_SVC_EXTERNAL.replace("type: LoadBalancer", "type: NodePort")
        bad = "---\n".join([BOUTIQUE_DEPLOY, BOUTIQUE_SVC_CLUSTERIP, bad_ext, BOUTIQUE_SA])
        self.write_boutique("boutique-prod", bad)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_boutique_extra_loadbalancer_service_is_refused(self):
        extra = BOUTIQUE_SVC_EXTERNAL.replace("name: frontend-external", "name: frontend-public")
        bad = "---\n".join([BOUTIQUE_DEPLOY, BOUTIQUE_SVC_CLUSTERIP, extra, BOUTIQUE_SA])
        self.write_boutique("boutique-prod", bad)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_bank_missing_frontend_service_is_refused(self):
        self.write_bank("bank-prod", BANK_DEPLOY)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_bank_missing_type_line_is_refused(self):
        no_type = BANK_SVC_TEMPLATE.format(svc_type="LoadBalancer").replace("  type: LoadBalancer\n", "")
        self.write_bank("bank-prod", "---\n".join([no_type, BANK_DEPLOY]))
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)

    def test_crlf_manifest_is_refused_not_rewritten(self):
        boutique = self.write_boutique("boutique-prod")
        crlf = boutique.read_bytes().replace(b"\n", b"\r\n")
        boutique.write_bytes(crlf)
        with self.assertRaises(SystemExit):
            clusterip_frontends.patch_repo(self.repo)
        self.assertEqual(boutique.read_bytes(), crlf)

    def test_usage_error_returns_exit_usage(self):
        self.assertEqual(clusterip_frontends.main(["clusterip_frontends.py"]), 2)


if __name__ == "__main__":
    unittest.main()
