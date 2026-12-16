"""Tests for the rootless packaging tools. Run: python3 -m unittest discover -s packaging/rootless/tests"""
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(HERE))
import macho_fixture  # noqa: E402
import rootless_tools as rt  # noqa: E402

FAKE_LDID = str(HERE / "fake-ldid")
# The synthetic app is not a complete Mach-O file, so these tests always use the stand-in.
# The real ldid is exercised on the real archived app by ci-check.sh.
REAL_LDID = None
LDID = FAKE_LDID


def make_app(directory: Path, short="1.0.0", build="1", cpu=rt.CPU_TYPE_ARM64, family=(2,), minimum="17.0") -> Path:
    app = directory / "MandarinTutor.app"
    app.mkdir(parents=True)
    info = {
        "CFBundleIdentifier": rt.BUNDLE_ID, "CFBundleExecutable": rt.EXECUTABLE,
        "CFBundleShortVersionString": short, "CFBundleVersion": build,
        "UIDeviceFamily": list(family), "MinimumOSVersion": minimum,
        "NSMicrophoneUsageDescription": "mic", "NSSpeechRecognitionUsageDescription": "speech",
        "CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"]}},
    }
    (app / "Info.plist").write_bytes(plistlib.dumps(info))
    (app / "AppIcon60x60@2x.png").write_bytes(b"png")
    header = struct.pack("<IIIIIIII", 0xFEEDFACF, cpu, 0, 2, 0, 0, 0, 0)
    (app / rt.EXECUTABLE).write_bytes(header + b"\0" * 64)
    (app / "_CodeSignature").mkdir()
    (app / "_CodeSignature" / "CodeResources").write_text("old")
    return app


def build(app: Path, out: Path, env_extra=None) -> subprocess.CompletedProcess:
    env = dict(os.environ, LDID=LDID, **(env_extra or {}))
    if not REAL_LDID:
        env["ALLOW_UNVERIFIED_SIGNATURE"] = "0"
    return subprocess.run([str(ROOT / "build-deb.sh"), str(app), str(out)], capture_output=True, text=True, env=env)


class SignatureTests(unittest.TestCase):
    """The validator reads the code signature itself, so a signing tool cannot vouch for itself."""

    ENTS = plistlib.dumps(rt.EXPECTED_ENTITLEMENTS)

    def exe(self) -> bytes:
        return (struct.pack("<IIIIIIII", 0xFEEDFACF, rt.CPU_TYPE_ARM64, 0, 2, 0, 0, 0, 0) + b"\x07" * 9000)

    def test_signed_file_yields_its_entitlements(self):
        entitlements, problems = rt.read_embedded_signature(macho_fixture.sign(self.exe(), self.ENTS))
        self.assertEqual(problems, [])
        self.assertEqual(entitlements, rt.EXPECTED_ENTITLEMENTS)

    def test_unsigned_file_is_reported(self):
        entitlements, problems = rt.read_embedded_signature(self.exe())
        self.assertIsNone(entitlements)
        self.assertTrue(any("LC_CODE_SIGNATURE" in p for p in problems), problems)

    def test_changed_code_breaks_the_page_hashes(self):
        signed = bytearray(macho_fixture.sign(self.exe(), self.ENTS))
        signed[5000] ^= 0xFF
        _, problems = rt.read_embedded_signature(bytes(signed))
        self.assertTrue(any("does not match its signed hash" in p for p in problems), problems)

    def test_entitlements_swapped_after_signing_are_not_sealed(self):
        signed = macho_fixture.sign(self.exe(), self.ENTS)
        other = plistlib.dumps({**rt.EXPECTED_ENTITLEMENTS, "platform-application": True})
        forged = signed.replace(self.ENTS, other.ljust(len(self.ENTS), b" ")[:len(self.ENTS)])
        _, problems = rt.read_embedded_signature(forged)
        self.assertTrue(any("entitlements" in p for p in problems), problems)

    def test_wrong_entitlements_are_visible(self):
        wrong = plistlib.dumps({"application-identifier": rt.BUNDLE_ID})
        entitlements, problems = rt.read_embedded_signature(macho_fixture.sign(self.exe(), wrong))
        self.assertEqual(problems, [])
        self.assertNotEqual(entitlements, rt.EXPECTED_ENTITLEMENTS)

    # DER blobs copied from a real CI run on macOS: what Homebrew's ldid wrote for the archived app,
    # and what Apple's codesign wrote for the same entitlements.
    LDID_DER = bytes.fromhex(
        "316a30320c166170706c69636174696f6e2d6964656e7469666965720c186172742e7368697069742e4d616e646172696e5475746f72"
        "30340c166b6579636861696e2d6163636573732d67726f757073301a0c186172742e7368697069742e4d616e646172696e5475746f72")
    APPLE_DER = bytes.fromhex(
        "706f020101b06a30320c166170706c69636174696f6e2d6964656e7469666965720c186172742e7368697069742e4d616e646172696e5475746f72"
        "30340c166b6579636861696e2d6163636573732d67726f757073301a0c186172742e7368697069742e4d616e646172696e5475746f72")

    def test_real_der_blobs_decode_to_the_pinned_entitlements(self):
        for blob in (self.LDID_DER, self.APPLE_DER):
            self.assertEqual(rt.decode_der_entitlements(blob), rt.EXPECTED_ENTITLEMENTS)

    def test_fixture_der_matches_the_real_bytes(self):
        self.assertEqual(macho_fixture.der_entitlements(rt.EXPECTED_ENTITLEMENTS), self.APPLE_DER)
        self.assertEqual(macho_fixture.der_entitlements(rt.EXPECTED_ENTITLEMENTS, apple_form=False), self.LDID_DER)

    def test_both_der_forms_are_accepted_when_they_match(self):
        for apple in (True, False):
            entitlements, problems = rt.read_embedded_signature(macho_fixture.sign(self.exe(), self.ENTS, apple_der=apple))
            self.assertEqual((entitlements, problems), (rt.EXPECTED_ENTITLEMENTS, []))

    def test_der_that_disagrees_with_the_xml_is_rejected(self):
        other = macho_fixture.der_entitlements({**rt.EXPECTED_ENTITLEMENTS, "platform-application": True})
        _, problems = rt.read_embedded_signature(macho_fixture.sign(self.exe(), self.ENTS, der_override=other))
        self.assertTrue(any("DER entitlements" in p and "differ" in p for p in problems), problems)

    def test_garbage_der_is_rejected(self):
        _, problems = rt.read_embedded_signature(macho_fixture.sign(self.exe(), self.ENTS, der_override=b"\x31\x7f"))
        self.assertTrue(any("cannot be decoded" in p for p in problems), problems)

    def test_resigning_replaces_the_old_signature(self):
        once = macho_fixture.sign(self.exe(), plistlib.dumps({"application-identifier": rt.BUNDLE_ID}))
        twice = macho_fixture.sign(once, self.ENTS)
        entitlements, problems = rt.read_embedded_signature(twice)
        self.assertEqual((entitlements, problems), (rt.EXPECTED_ENTITLEMENTS, []))


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def built(self, **kw) -> Path:
        app = make_app(self.tmp / f"app-{len(list(self.tmp.iterdir()))}", **kw)
        out = self.tmp / "out"
        result = build(app, out)
        self.assertEqual(result.returncode, 0, result.stderr)
        return Path(result.stdout.strip())

    def test_build_produces_valid_rootless_package(self):
        deb = self.built()
        self.assertEqual(deb.name, "art.shipit.mandarintutor_1.0.0-1_iphoneos-arm64.deb")
        errors, _ = rt.validate_deb(deb, ldid=LDID, require_signature=True)
        self.assertEqual(errors, [])
        control = rt.Deb(deb).control
        self.assertEqual(control["Architecture"], "iphoneos-arm64")
        self.assertEqual(control["Version"], "1.0.0-1")

    def test_payload_is_only_under_var_jb_and_old_signature_removed(self):
        names = [m.name for m in rt.Deb(self.built()).data_tar.getmembers()]
        self.assertTrue(all(n in (".", "./", "./var") or n.startswith("./var/jb") for n in names), names)
        self.assertFalse(any("_CodeSignature" in n for n in names))
        self.assertIn("./var/jb/Applications/MandarinTutor.app/MandarinTutor", names)

    def test_dpkg_accepts_package_and_scripts_are_posix_sh(self):
        deb = self.built()
        info = subprocess.run(["dpkg-deb", "-I", str(deb)], capture_output=True, text=True)
        self.assertEqual(info.returncode, 0, info.stderr)
        for name in ("preinst", "postinst", "prerm", "postrm"):
            text = (ROOT / name).read_text()
            self.assertTrue(text.startswith("#!/var/jb/bin/sh\n"))
            for bashism in ("[[", "function ", "source "):
                self.assertNotIn(bashism, text, f"{name} uses {bashism!r}")
            if shutil.which("dash"):
                self.assertEqual(subprocess.run(["dash", "-n", str(ROOT / name)]).returncode, 0, name)

    def test_extracted_package_has_expected_owners_and_modes(self):
        deb = self.built()
        out = self.tmp / "x"
        subprocess.run(["dpkg-deb", "-x", str(deb), str(out)], check=True)
        exe = out / "var/jb/Applications/MandarinTutor.app/MandarinTutor"
        self.assertTrue(os.access(exe, os.X_OK))
        for member in rt.Deb(deb).data_tar.getmembers():
            self.assertEqual((member.uid, member.gid), (0, 0))

    def test_wrong_architecture_is_rejected(self):
        app = make_app(self.tmp / "a", cpu=0x01000007)  # x86_64
        result = build(app, self.tmp / "o")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("arm64", result.stderr)

    def test_iphone_only_or_high_minimum_os_rejected(self):
        for kw, text in (({"family": (1,)}, "UIDeviceFamily"), ({"minimum": "18.0"}, "MinimumOSVersion")):
            app = make_app(self.tmp / f"b{text}", **kw)
            result = build(app, self.tmp / f"o{text}")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(text, result.stderr)

    def test_unsigned_executable_is_rejected(self):
        deb = self.built()
        work = self.tmp / "re"
        subprocess.run(["dpkg-deb", "-R", str(deb), str(work)], check=True)
        exe = work / "var/jb/Applications/MandarinTutor.app/MandarinTutor"
        exe.write_bytes(macho_fixture.strip_signature(exe.read_bytes()))
        stripped = self.tmp / "stripped.deb"
        subprocess.run(["dpkg-deb", "--root-owner-group", "-Zxz", "-b", str(work), str(stripped)], check=True, capture_output=True)
        errors, _ = rt.validate_deb(stripped, ldid=LDID, require_signature=True)
        self.assertTrue(any("signed" in e or "entitlements" in e for e in errors), errors)

    def test_scripts_never_delete_and_unregister_only_on_remove(self):
        for name in ("preinst", "postinst", "prerm", "postrm"):
            self.assertNotRegex((ROOT / name).read_text(), r"(^|[;&|\s])(rm|rmdir|unlink)\s", name)
        prerm = (ROOT / "prerm").read_text()
        self.assertIn("remove)", prerm)
        self.assertNotIn("upgrade", prerm)

    def test_script_that_deletes_is_rejected(self):
        deb = self.built()
        work = self.tmp / "bad"
        subprocess.run(["dpkg-deb", "-R", str(deb), str(work)], check=True)
        with open(work / "DEBIAN/postrm", "a") as f:
            f.write("rm -rf /var/mobile/Containers\n")
        bad = self.tmp / "bad.deb"
        subprocess.run(["dpkg-deb", "--root-owner-group", "-Zxz", "-b", str(work), str(bad)], check=True, capture_output=True)
        errors, _ = rt.validate_deb(bad, ldid=LDID)
        self.assertTrue(any("delete" in e for e in errors), errors)

    def test_entitlements_are_pinned_to_keychain_identity(self):
        ents = plistlib.loads((ROOT / "entitlements.plist").read_bytes())
        self.assertEqual(ents, rt.EXPECTED_ENTITLEMENTS)
        for forbidden in ("com.apple.private.security.no-sandbox", "com.apple.private.security.container-required",
                          "com.apple.private.security.no-container", "platform-application"):
            self.assertNotIn(forbidden, ents)


class VersionTests(unittest.TestCase):
    def test_ordering(self):
        c = rt.compare_versions
        self.assertLess(c("1.0.0-1", "1.0.0-2"), 0)
        self.assertLess(c("1.0.0-9", "1.0.0-10"), 0)
        self.assertLess(c("1.0.9-1", "1.0.10-1"), 0)
        self.assertLess(c("1.0.0~beta-1", "1.0.0-1"), 0)
        self.assertLess(c("1.9.0-5", "1.10.0-1"), 0)
        self.assertEqual(c("2.0.0-1", "2.0.0-1"), 0)
        self.assertGreater(c("1.0.1-1", "1.0.0-99"), 0)


class RepoTests(unittest.TestCase):
    URL = "https://example.invalid/mandarin-tutor/"

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.debs = self.tmp / "debs"
        for build_no in ("1", "2"):
            app = make_app(self.tmp / f"app{build_no}", build=build_no)
            self.assertEqual(build(app, self.debs).returncode, 0)
        self.repo = self.tmp / "repo"
        rt.build_repo(self.debs, self.repo, self.URL)

    def validate(self):
        return rt.validate_repo(self.repo, self.URL, ldid=LDID, require_signature=True)

    def test_repo_is_valid_and_complete(self):
        self.assertEqual(self.validate(), [])
        for name in ("Release", "Packages", "Packages.gz", "Packages.bz2", "Packages.xz", "CydiaIcon.png", ".nojekyll"):
            self.assertTrue((self.repo / name).exists(), name)

    def test_packages_lists_both_versions_with_real_hashes(self):
        stanzas = rt.parse_stanzas((self.repo / "Packages").read_text())
        self.assertEqual([s["Version"] for s in stanzas], ["1.0.0-1", "1.0.0-2"])
        for s in stanzas:
            raw = (self.repo / s["Filename"]).read_bytes()
            self.assertEqual(s["SHA256"], hashlib.sha256(raw).hexdigest())
            self.assertTrue(s["SileoDepiction"].startswith(self.URL))

    def test_depiction_is_valid_json(self):
        data = json.loads(next((self.repo / "depictions").glob("*/depiction.json")).read_text())
        self.assertEqual(data["class"], "DepictionTabView")

    def test_apt_ftparchive_agrees_when_available(self):
        if not shutil.which("apt-ftparchive"):
            self.skipTest("apt-ftparchive not installed")
        out = subprocess.run(["apt-ftparchive", "packages", "debs"], cwd=self.repo, capture_output=True, text=True).stdout
        mine = rt.parse_stanzas((self.repo / "Packages").read_text())
        theirs = rt.parse_stanzas(out)
        self.assertEqual([s["SHA256"] for s in mine], [s["SHA256"] for s in theirs])

    def test_tampered_package_is_detected(self):
        deb = next((self.repo / "debs").glob("*_1.0.0-2_*.deb"))
        deb.write_bytes(deb.read_bytes() + b"x")
        self.assertTrue(any("does not match" in e for e in self.validate()))

    def test_stale_release_hash_is_detected(self):
        (self.repo / "Packages").write_bytes((self.repo / "Packages").read_bytes() + b"\n")
        self.assertTrue(any("Release" in e for e in self.validate()))

    def test_missing_depiction_is_detected(self):
        shutil.rmtree(self.repo / "depictions")
        self.assertTrue(any("depiction" in e for e in self.validate()))

    def test_upgrade_check(self):
        packages = (self.repo / "Packages").read_text()
        newer = make_app(self.tmp / "app3", build="3")
        self.assertEqual(build(newer, self.tmp / "d3").returncode, 0)
        new_deb = next((self.tmp / "d3").glob("*.deb"))
        self.assertEqual(rt.check_upgrade(new_deb, packages), [])
        same = next(self.debs.glob("*_1.0.0-2_*.deb"))
        self.assertTrue(rt.check_upgrade(same, packages))
        older = next(self.debs.glob("*_1.0.0-1_*.deb"))
        self.assertTrue(rt.check_upgrade(older, packages))

    def test_republishing_keeps_old_versions(self):
        app = make_app(self.tmp / "app3", build="3")
        self.assertEqual(build(app, self.debs).returncode, 0)
        out = self.tmp / "repo2"
        self.assertEqual(rt.build_repo(self.debs, out, self.URL), ["1.0.0-1", "1.0.0-2", "1.0.0-3"])


if __name__ == "__main__":
    unittest.main()
