"""Delivery contracts against temporary installs and divergent Git branches."""

import hashlib
import io
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import release


class InstallTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.mods = self.root / "mods"
        self.beta = self.mods / release.BETA
        self.stable = self.mods / release.STABLE
        self.backups = self.root / "backups"
        for directory, item_id in ((self.beta, "456"), (self.stable, "123")):
            directory.mkdir(parents=True)
            (directory / "id.txt").write_text(f"{item_id}\n\nWorkshop metadata\n")
            (directory / "main.lua").write_text("old")
        (self.beta / "personal.txt").write_text("preserve")
        self.before = release.snapshot(self.beta)
        self.stable_before = release.snapshot(self.stable)

    def payload(self, extra=None):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, data in {
                "main.lua": "current", "options.lua": "", "info.txt": f"name = {release.BETA}\n",
                "LICENSE": "", "ADDITIONAL-PERMISSION": "", "scripts/server.lua": "new file",
            }.items():
                archive.writestr(f"{release.BETA}/{name}", data)
            if extra:
                archive.writestr(extra, "unexpected")
        return buffer.getvalue()

    def test_update_and_backup(self):
        release.install_beta(self.payload(), self.mods, self.backups)
        self.assertEqual((self.beta / "main.lua").read_text(), "current")
        self.assertEqual((self.beta / "scripts/server.lua").read_text(), "new file")
        self.assertEqual((self.beta / "personal.txt").read_text(), "preserve")
        self.assertEqual((self.beta / "id.txt").read_bytes(), self.before[Path("id.txt")])
        self.assertEqual(release.snapshot(self.stable), self.stable_before)
        backup, = self.backups.glob("*/before.tar.gz")
        with tarfile.open(backup) as archive:
            self.assertEqual(archive.extractfile(f"{release.BETA}/main.lua").read(), b"old")
        self.assertEqual(release.package.sha256(backup), backup.with_name("SHA256SUMS").read_text().split()[0])

    def test_rejects_wrong_id_and_unsafe_zip(self):
        with self.assertRaisesRegex(ValueError, "Unexpected path"):
            release.install_beta(self.payload(f"{release.BETA}/../{release.STABLE}/main.lua"), self.mods, self.backups)
        self.assertEqual(release.snapshot(self.beta), self.before)
        (self.stable / "id.txt").write_text("456\n\ndifferent metadata")
        with self.assertRaisesRegex(ValueError, "share a Workshop ID"):
            release.install_beta(self.payload(), self.mods, self.backups)
        self.assertEqual(release.snapshot(self.beta), self.before)
        self.assertFalse(self.backups.exists())

    def test_restore_on_failed_verification(self):
        with patch.object(release, "verify_installation", side_effect=ValueError("verification failed")):
            with self.assertRaisesRegex(ValueError, "verification failed"):
                release.install_beta(self.payload(), self.mods, self.backups)
        self.assertEqual(release.snapshot(self.beta), self.before)
        self.assertEqual(release.snapshot(self.stable), self.stable_before)
        self.assertFalse((self.mods / ".osp-beta-install.lock").exists())

    def test_checksum_mismatch(self):
        payload = self.payload()
        install = self.root / "OpenSessionPanelBeta-1.5.1.zip"
        source = self.root / "OpenSessionPanelBeta-1.5.1-source.zip"
        install.write_bytes(payload)
        source.write_bytes(b"source")
        (self.root / "SHA256SUMS").write_text(
            f"{hashlib.sha256(payload).hexdigest()}  {install.name}\n"
            f"{release.package.sha256(source)}  {source.name}\n"
        )
        self.assertEqual(release.verified_install_zip(self.root, "1.5.1"), payload)
        source.write_bytes(b"modified")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            release.verified_install_zip(self.root, "1.5.1")


class PromotionTest(unittest.TestCase):
    def git(self, *args):
        return release.git(self.repo, *args).stdout

    def write(self, name, content):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)

    def commit(self):
        self.git("add", "-A")
        self.git(
            "-c", "user.name=Release Test", "-c", "user.email=test@example.invalid",
            "-c", "commit.gpgsign=false", "commit", "-qm", "fixture",
        )
        return self.git("rev-parse", "HEAD").decode().strip()

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.output = self.root / "promotion.patch"
        self.git("init", "-qb", "main", "--template=")
        self.write("mod/scripts/common.lua", 'OSP = { version = "1.5.2" }\n')
        self.write("mod/scripts/strings.lua", 'pause_button = "Session Panel Beta"\npause_button = "Painel da sessão Beta"\n')
        self.write("mod/scripts/spanish.lua", 'pause_button="Panel de sesión Beta"\n')
        self.write("mod/info.txt", "name = Open Session Panel\n")
        self.write("mod/scripts/example.lua", "-- original\n\n\n\n\nreturn 'savegame.mod.osp.value'\n")
        self.write("mod/scripts/removed.lua", "-- original\n")
        self.write("tests/test_contract.lua", "return 'original contract'\n")
        self.write("tools/check.py", """
from pathlib import Path
assert 'savegame.mod.osp.final' in Path('mod/scripts/example.lua').read_text()
assert Path('mod/scripts/example.lua').read_text().startswith('-- on Stable')
assert '9.9.9' in Path('mod/scripts/common.lua').read_text()
assert Path('mod/info.txt').read_text() == 'name = Open Session Panel\\n'
assert Path('mod/scripts/new.lua').exists()
assert not Path('mod/scripts/removed.lua').exists()
assert 'Beta' not in Path('mod/scripts/strings.lua').read_text()
assert 'pause_button="Panel de sesión"' in Path('mod/scripts/spanish.lua').read_text()
""")
        self.commit()
        self.git("switch", "-qc", "beta")
        self.write("mod/scripts/common.lua", 'OSP = { version = "1.5.1" }\n')
        self.write("mod/info.txt", "name = Open Session Panel Beta\n")
        self.write("mod/scripts/example.lua", "-- original\n\n\n\n\nreturn 'savegame.mod.osp_beta.value'\n")
        self.start = self.commit()
        self.write("mod/scripts/example.lua", "-- original\n\n\n\n\nreturn 'savegame.mod.osp_beta.final'\n")
        self.write("mod/scripts/new.lua", "return 'Open Session Panel Beta'\n")
        self.write("tests/test_contract.lua", "return 'beta contract'\n")
        self.write("tests/test_release.py", "# Beta-only release harness change\n")
        (self.repo / "mod/scripts/removed.lua").unlink()
        self.end = self.commit()
        self.git("switch", "-q", "main")
        self.write("mod/scripts/example.lua", "-- on Stable\n\n\n\n\nreturn 'savegame.mod.osp.value'\n")
        self.base = self.commit()
        self.write("local-doc.md", "staged work")
        self.git("add", "local-doc.md")

    def test_three_way_patch_keeps_stable_edits(self):
        before = self.git("diff", "HEAD")
        release.prepare_patch(self.repo, self.start, self.end, self.base, "9.9.9", self.output)
        text = self.output.read_text()
        self.assertIn(f"Base-Commit: {self.base}", text)
        self.assertIn("deleted file mode", text)
        self.assertIn("new file mode", text)
        self.assertIn("tests/test_contract.lua", text)
        self.assertIn("beta contract", text)
        self.assertNotIn("tests/test_release.py", text)
        self.assertIn("savegame.mod.osp.final", text)
        self.assertNotIn("osp_beta", text)
        self.assertNotIn("local-doc", text)
        self.assertEqual(self.git("diff", "HEAD"), before)
        self.assertEqual(self.git("rev-parse", "main").decode().strip(), self.base)
        self.assertEqual(self.git("rev-parse", "beta").decode().strip(), self.end)

    def test_conflict_leaves_no_patch(self):
        self.write("mod/scripts/example.lua", "-- on Stable\n\n\n\n\nreturn 'stable conflict'\n")
        base = self.commit()
        with self.assertRaisesRegex(ValueError, "Promotion conflicts: mod/scripts/example.lua"):
            release.prepare_patch(self.repo, self.start, self.end, base, "9.9.9", self.output)
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
