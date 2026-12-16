"""Installs, upgrades, removes and purges the package with the real dpkg in a scratch root.

dpkg runs the real maintainer scripts. /var/jb/bin/sh and a recording uicache stand in for the
jailbreak's, so this proves the script logic and dpkg's file handling, not behaviour on an iPad.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_rootless import LDID, ROOT, build, make_app  # noqa: E402


def can_run() -> bool:
    return shutil.which("dpkg") is not None and os.geteuid() == 0 and not Path("/var/jb").exists()


@unittest.skipUnless(can_run(), "needs dpkg, root, and no existing /var/jb")
class LifecycleTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.log = self.tmp / "uicache.log"
        jb = Path("/var/jb")
        (jb / "bin").mkdir(parents=True)
        (jb / "usr/bin").mkdir(parents=True)
        self.addCleanup(shutil.rmtree, "/var/jb", True)
        (jb / "bin/sh").symlink_to("/bin/dash")
        stub = jb / "usr/bin/uicache"
        stub.write_text(f'#!/bin/sh\necho "uicache $*" >> {self.log}\n')
        stub.chmod(0o755)
        self.root = self.tmp / "root"
        self.admin = self.root / "var/lib/dpkg"
        for sub in ("info", "updates", "triggers"):
            (self.admin / sub).mkdir(parents=True)
        (self.admin / "status").write_text("")
        self.debs = {}
        for number in ("1", "2"):
            app = make_app(self.tmp / f"app{number}", build=number)
            self.assertEqual(build(app, self.tmp / "debs").returncode, 0)
        self.app = self.root / "var/jb/Applications/MandarinTutor.app"
        # Stands in for the app's data container, which lives outside the package.
        self.data = self.tmp / "container" / "Accounts.sqlite"
        self.data.parent.mkdir()
        self.data.write_text("learner data")

    def deb(self, number):
        return next((self.tmp / "debs").glob(f"*_1.0.0-{number}_*.deb"))

    def dpkg(self, *args):
        cmd = ["dpkg", f"--admindir={self.admin}", f"--instdir={self.root}", "--force-not-root",
               "--force-architecture", "--force-depends", "--force-script-chrootless", *args]
        result = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def test_install_registers_the_app(self):
        self.dpkg("-i", str(self.deb("1")))
        self.assertTrue((self.app / "MandarinTutor").is_file())
        self.assertEqual(self.calls(), ["uicache -p /var/jb/Applications/MandarinTutor.app"])

    def test_upgrade_replaces_app_registers_again_and_keeps_data(self):
        self.dpkg("-i", str(self.deb("1")))
        self.dpkg("-i", str(self.deb("2")))
        info = subprocess.run(["dpkg-deb", "-f", str(self.deb("2")), "Version"], capture_output=True, text=True).stdout.strip()
        status = (self.admin / "status").read_text()
        self.assertIn(f"Version: {info}", status)
        self.assertNotIn("uicache -u", " ".join(self.calls()), "an upgrade must not unregister the app")
        self.assertEqual(self.calls().count("uicache -p /var/jb/Applications/MandarinTutor.app"), 2)
        self.assertEqual(self.data.read_text(), "learner data")

    def test_downgrade_with_data_present_does_not_touch_data(self):
        self.dpkg("-i", str(self.deb("2")))
        self.dpkg("-i", str(self.deb("1")))
        self.assertEqual(self.data.read_text(), "learner data")

    def test_remove_unregisters_but_keeps_data_and_reinstall_works(self):
        self.dpkg("-i", str(self.deb("1")))
        self.dpkg("-r", "art.shipit.mandarintutor")
        self.assertFalse(self.app.exists())
        self.assertIn("uicache -u /var/jb/Applications/MandarinTutor.app", self.calls())
        self.assertEqual(self.data.read_text(), "learner data")
        self.dpkg("-i", str(self.deb("1")))
        self.assertTrue(self.app.exists())

    def test_purge_also_keeps_data(self):
        self.dpkg("-i", str(self.deb("1")))
        result = self.dpkg("-P", "art.shipit.mandarintutor")
        self.assertIn("were not deleted", result.stdout + result.stderr)
        self.assertEqual(self.data.read_text(), "learner data")

    def test_missing_uicache_does_not_fail_install(self):
        Path("/var/jb/usr/bin/uicache").unlink()
        self.dpkg("-i", str(self.deb("1")))
        self.assertTrue(self.app.exists())


if __name__ == "__main__":
    unittest.main()
