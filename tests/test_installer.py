#!/usr/bin/env python3
"""Exercise install.sh modes using temporary home and XDG paths."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash")
MANAGED_FILES = (
    "shell.qml",
    "components/AlbumArt.qml",
    "components/AudioBars.qml",
    "components/CompactView.qml",
    "components/ExpandedView.qml",
    "components/Island.qml",
    "components/MarqueeText.qml",
    "components/PowerMenu.qml",
    "components/SettingsWindow.qml",
    "config/Settings.qml",
    "services/Cava.qml",
    "services/PanelWatcher.qml",
    "services/Spotify.qml",
    "services/SystemMonitor.qml",
    "services/WallpaperAccent.qml",
    "utils/TextUtils.js",
    "cava-pocketdots.conf",
    "LICENSE",
    "README.md",
)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree_snapshot(root: Path) -> dict[str, str]:
    return {
        str(path.relative_to(root)): digest(path)
        for path in sorted(root.rglob("*"))
        if path.is_file()
    }


class InstallerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="orbyte-installer-")
        self.addCleanup(self.temporary.cleanup)
        self.temp_root = Path(self.temporary.name)
        self.home = self.temp_root / "home"
        self.xdg = self.home / ".config"
        self.home.mkdir()
        self.env = os.environ.copy()
        self.env["HOME"] = str(self.home)
        self.env["XDG_CONFIG_HOME"] = str(self.xdg)
        self.target = self.xdg / "quickshell" / "pocket-dots"

    def run_installer(
        self,
        source: Path = ROOT,
        *,
        env: dict[str, str] | None = None,
        args: tuple[str, ...] = (),
        input_text: str | None = None,
    ) -> subprocess.CompletedProcess[str]:
        run_env = self.env.copy()
        if env:
            run_env.update(env)
        return subprocess.run(
            [BASH or "bash", str(source / "install.sh"), *args],
            env=run_env,
            input=input_text,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )

    def copy_source(self, name: str = "release") -> Path:
        destination = self.temp_root / name
        shutil.copytree(ROOT, destination)
        return destination

    def assert_no_transaction_leftovers(self) -> None:
        quickshell_home = self.xdg / "quickshell"
        self.assertFalse((quickshell_home / ".pocket-dots.install-lock").exists())
        self.assertFalse(
            (quickshell_home / ".pocket-dots.install-transaction").exists()
        )

    def make_mv_wrapper(self, mode: str) -> tuple[Path, Path]:
        bin_dir = self.temp_root / f"bin-{mode}"
        bin_dir.mkdir()
        wrapper = bin_dir / "mv"
        flag = self.temp_root / f"mv-{mode}.flag"
        count = self.temp_root / f"mv-{mode}.count"
        flag.write_text("interrupt once", encoding="utf-8")
        original_mv = shutil.which("mv")
        assert original_mv
        wrapper.write_text(
            f"""#!{sys.executable}
import os
from pathlib import Path
import signal
import subprocess
import sys

arguments = sys.argv[1:]
destination = arguments[-1]
target = os.environ["ORBYTE_TEST_TARGET"]
flag = Path(os.environ["ORBYTE_TEST_MV_FLAG"])
count_path = Path(os.environ["ORBYTE_TEST_MV_COUNT"])

if destination.startswith(target + os.sep):
    count = int(count_path.read_text() if count_path.exists() else "0") + 1
    count_path.write_text(str(count))
    if count == 2 and flag.exists():
        flag.unlink()
        if os.environ["ORBYTE_TEST_MV_MODE"] == "kill":
            os.kill(os.getppid(), signal.SIGKILL)
            raise SystemExit(137)
        raise SystemExit(73)

os.execv({original_mv!r}, [{original_mv!r}, *arguments])
""",
            encoding="utf-8",
        )
        wrapper.chmod(0o755)
        return bin_dir, flag

    def test_fresh_install_copies_runtime_allowlist_only(self) -> None:
        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stderr)

        expected = set(MANAGED_FILES) | {
            "config/settings.json",
            ".orbyte-managed-files",
        }
        self.assertEqual(set(tree_snapshot(self.target)), expected)
        self.assertEqual(
            (self.target / "config/settings.json").read_bytes(),
            (ROOT / "config/settings.json").read_bytes(),
        )
        installed_readme = (self.target / "README.md").read_text(encoding="utf-8")
        self.assertIn(
            "The screenshot gallery is in the repository README",
            installed_readme,
        )
        self.assertNotIn("![", installed_readme)
        self.assertNotIn("./docs/screenshots/", installed_readme)
        self.assertNotIn("[`install.sh`](./install.sh)", installed_readme)
        self.assertNotIn(
            "[`tests/run_tests.py`](./tests/run_tests.py)", installed_readme
        )
        self.assertIn("`install.sh` syntax", installed_readme)
        self.assertIn("`tests/run_tests.py`", installed_readme)
        self.assertIn("Remote Spotify album artwork is temporarily", installed_readme)
        self.assertIn("## Quick start", installed_readme)
        self.assertIn(
            "![Expanded Spotify playback and visualizer]",
            (ROOT / "README.md").read_text(encoding="utf-8"),
        )
        manifest = (self.target / ".orbyte-managed-files").read_text(
            encoding="utf-8"
        ).splitlines()
        self.assertEqual(manifest[0], "orbyte-managed-files-v2")
        self.assertEqual(len(manifest), len(MANAGED_FILES) + 1)
        for line, filename in zip(manifest[1:], MANAGED_FILES, strict=True):
            recorded_digest, recorded_file = line.split("  ", maxsplit=1)
            self.assertRegex(recorded_digest, r"^[0-9a-f]{64}$")
            self.assertEqual(recorded_file, filename)
            self.assertEqual(recorded_digest, digest(self.target / filename))
        self.assertIn("qs --no-duplicate --config pocket-dots", result.stdout)
        self.assert_no_transaction_leftovers()

    def test_repeated_install_is_idempotent(self) -> None:
        first = self.run_installer()
        self.assertEqual(first.returncode, 0, first.stderr)
        before = tree_snapshot(self.target)

        second = self.run_installer()
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(tree_snapshot(self.target), before)
        self.assert_no_transaction_leftovers()

    def test_upgrade_replaces_owned_files_but_keeps_legacy_settings(self) -> None:
        source = self.copy_source()
        first = self.run_installer(source)
        self.assertEqual(first.returncode, 0, first.stderr)

        installed_readme = self.target / "README.md"
        installed_readme.write_text(
            (source / "README.md").read_text(encoding="utf-8"),
            encoding="utf-8",
        )
        manifest_path = self.target / ".orbyte-managed-files"
        manifest = manifest_path.read_text(encoding="utf-8").splitlines()
        for index, line in enumerate(manifest):
            if line.endswith("  README.md"):
                manifest[index] = f"{digest(source / 'README.md')}  README.md"
                break
        else:
            self.fail("installed ownership manifest has no README.md entry")
        manifest_path.write_text("\n".join(manifest) + "\n", encoding="utf-8")

        legacy = self.target / "config/settings.json"
        legacy.write_text('{"legacy":"custom"}\n', encoding="utf-8")
        old_shell = (self.target / "shell.qml").read_text(encoding="utf-8")
        with (source / "shell.qml").open("a", encoding="utf-8") as shell:
            shell.write("\n// installer upgrade fixture\n")

        upgraded = self.run_installer(source)
        self.assertEqual(upgraded.returncode, 0, upgraded.stderr)
        self.assertNotEqual(
            (self.target / "shell.qml").read_text(encoding="utf-8"), old_shell
        )
        installed_readme_text = installed_readme.read_text(encoding="utf-8")
        self.assertIn(
            "The screenshot gallery is in the repository README",
            installed_readme_text,
        )
        self.assertNotIn("![", installed_readme_text)
        self.assertNotIn("[`install.sh`](./install.sh)", installed_readme_text)
        self.assertNotIn(
            "[`tests/run_tests.py`](./tests/run_tests.py)", installed_readme_text
        )
        self.assertIn("`install.sh` syntax", installed_readme_text)
        self.assertIn("`tests/run_tests.py`", installed_readme_text)
        self.assertEqual(legacy.read_text(encoding="utf-8"), '{"legacy":"custom"}\n')
        self.assert_no_transaction_leftovers()

    def test_user_settings_extra_files_and_autostart_are_preserved(self) -> None:
        settings = self.xdg / "pocket-dots" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text('{"user":"kept"}\n', encoding="utf-8")
        custom = self.target / "my-notes.txt"
        custom.parent.mkdir(parents=True)
        custom.write_text("unowned file\n", encoding="utf-8")
        autostart = self.xdg / "autostart" / "pocket-dots.desktop"
        autostart.parent.mkdir(parents=True)
        autostart.write_text("user-owned autostart\n", encoding="utf-8")
        before = {
            settings: digest(settings),
            custom: digest(custom),
            autostart: digest(autostart),
        }

        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stderr)
        for path, expected_digest in before.items():
            self.assertEqual(digest(path), expected_digest, str(path))

    def test_existing_legacy_file_is_never_overwritten(self) -> None:
        legacy = self.target / "config" / "settings.json"
        legacy.parent.mkdir(parents=True)
        legacy.write_text('{"recovery":"preserve"}\n', encoding="utf-8")

        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            legacy.read_text(encoding="utf-8"), '{"recovery":"preserve"}\n'
        )

    def test_missing_required_command_fails_before_creating_install_paths(self) -> None:
        bin_dir = self.temp_root / "missing-qs-bin"
        bin_dir.mkdir()
        for name in (
            "rpm",
            "loginctl",
            "systemctl",
            "busctl",
            "cp",
            "mkdir",
            "mv",
            "rm",
            "mktemp",
            "cmp",
            "grep",
            "rmdir",
        ):
            executable = shutil.which(name)
            self.assertIsNotNone(executable, name)
            (bin_dir / name).symlink_to(executable)

        result = self.run_installer(env={"PATH": str(bin_dir)})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("qs", result.stderr)
        self.assertIn("quickshell", result.stderr)
        self.assertFalse((self.xdg / "quickshell").exists())

    def test_missing_cmp_and_grep_report_correct_packages_before_path_changes(self) -> None:
        required_commands = (
            "rpm",
            "qs",
            "loginctl",
            "systemctl",
            "busctl",
            "cp",
            "mkdir",
            "mv",
            "rm",
            "mktemp",
            "cmp",
            "grep",
            "rmdir",
            "sha256sum",
            "ln",
        )
        for missing_command, package in (("cmp", "diffutils"), ("grep", "grep")):
            for args, mode in (((), "install"), (("--uninstall",), "uninstall")):
                with self.subTest(command=missing_command, mode=mode):
                    bin_dir = self.temp_root / f"missing-{missing_command}-{mode}-bin"
                    bin_dir.mkdir()
                    for name in required_commands:
                        if name == missing_command:
                            continue
                        executable = BASH if name == "qs" else shutil.which(name)
                        self.assertIsNotNone(executable, name)
                        (bin_dir / name).symlink_to(executable)

                    result = self.run_installer(
                        env={"PATH": str(bin_dir)},
                        args=args,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(
                        f"{missing_command} (Fedora package: {package})",
                        result.stderr,
                    )
                    self.assertIn("No packages were installed.", result.stderr)
                    self.assertFalse((self.xdg / "quickshell").exists())
                    self.assert_no_transaction_leftovers()

    def test_missing_required_fedora_package_fails_actionably(self) -> None:
        bin_dir = self.temp_root / "missing-package-bin"
        bin_dir.mkdir()
        fake_rpm = bin_dir / "rpm"
        fake_rpm.write_text(
            f"""#!{sys.executable}
import sys
sys.exit(1 if sys.argv[-1] == "qt6-qtdeclarative" else 0)
""",
            encoding="utf-8",
        )
        fake_rpm.chmod(0o755)

        result = self.run_installer(
            env={"PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}"}
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("qt6-qtdeclarative", result.stderr)
        self.assertIn("sudo dnf install", result.stderr)
        self.assertFalse((self.xdg / "quickshell").exists())

    def test_failed_upgrade_rolls_back_all_owned_files(self) -> None:
        source = self.copy_source("rollback-release")
        installed = self.run_installer(source)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        before = tree_snapshot(self.target)
        with (source / "shell.qml").open("a", encoding="utf-8") as shell:
            shell.write("\n// failed upgrade fixture\n")

        bin_dir, flag = self.make_mv_wrapper("fail")
        result = self.run_installer(
            source,
            env={
                "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
                "ORBYTE_TEST_TARGET": str(self.target),
                "ORBYTE_TEST_MV_FLAG": str(flag),
                "ORBYTE_TEST_MV_COUNT": str(self.temp_root / "mv-fail.count"),
                "ORBYTE_TEST_MV_MODE": "fail",
            },
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(tree_snapshot(self.target), before)
        self.assert_no_transaction_leftovers()

    def test_interrupted_upgrade_recovers_on_next_run(self) -> None:
        source = self.copy_source("interrupted-release")
        installed = self.run_installer(source)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        with (source / "shell.qml").open("a", encoding="utf-8") as shell:
            shell.write("\n// interrupted upgrade fixture\n")

        bin_dir, flag = self.make_mv_wrapper("kill")
        interrupted = self.run_installer(
            source,
            env={
                "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
                "ORBYTE_TEST_TARGET": str(self.target),
                "ORBYTE_TEST_MV_FLAG": str(flag),
                "ORBYTE_TEST_MV_COUNT": str(self.temp_root / "mv-kill.count"),
                "ORBYTE_TEST_MV_MODE": "kill",
            },
        )
        self.assertEqual(interrupted.returncode, -signal.SIGKILL)
        self.assertTrue(
            (self.xdg / "quickshell" / ".pocket-dots.install-transaction").exists()
        )

        recovered = self.run_installer(source)
        self.assertEqual(recovered.returncode, 0, recovered.stderr)
        self.assertIn("Recovering interrupted Orbyte installation", recovered.stdout)
        self.assertEqual(
            (self.target / "shell.qml").read_bytes(),
            (source / "shell.qml").read_bytes(),
        )
        self.assert_no_transaction_leftovers()

    def test_custom_xdg_config_home_is_the_install_root(self) -> None:
        custom_xdg = self.temp_root / "custom-config"
        custom_xdg.mkdir()
        result = self.run_installer(
            env={"XDG_CONFIG_HOME": str(custom_xdg)}
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(
            (custom_xdg / "quickshell" / "pocket-dots" / "shell.qml").is_file()
        )
        self.assertFalse(
            (self.home / ".config" / "quickshell" / "pocket-dots").exists()
        )

    def test_unrelated_collision_is_refused_without_modification(self) -> None:
        self.target.mkdir(parents=True)
        collision = self.target / "shell.qml"
        collision.write_text("unrelated shell\n", encoding="utf-8")
        before = digest(collision)

        result = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to overwrite an unrelated file", result.stderr)
        self.assertEqual(digest(collision), before)
        self.assertFalse((self.target / ".orbyte-managed-files").exists())

    def test_verified_uninstall_preserves_user_data_and_is_repeatable(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)

        settings = self.xdg / "pocket-dots" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text('{"keep":"settings"}\n', encoding="utf-8")
        legacy = self.target / "config" / "settings.json"
        legacy.write_text('{"keep":"legacy"}\n', encoding="utf-8")
        unrelated = self.target / "user-data" / "nested" / "notes.txt"
        unrelated.parent.mkdir(parents=True)
        unrelated.write_text("keep this\n", encoding="utf-8")
        preserved = {path: digest(path) for path in (settings, legacy, unrelated)}

        removed = self.run_installer(args=("--uninstall",))
        self.assertEqual(removed.returncode, 0, removed.stderr)
        for filename in MANAGED_FILES:
            self.assertFalse((self.target / filename).exists(), filename)
        self.assertFalse((self.target / ".orbyte-managed-files").exists())
        self.assertTrue(self.target.is_dir())
        for path, expected_digest in preserved.items():
            self.assertEqual(digest(path), expected_digest)

        repeated = self.run_installer(args=("--uninstall",))
        self.assertEqual(repeated.returncode, 0, repeated.stderr)
        for path, expected_digest in preserved.items():
            self.assertEqual(digest(path), expected_digest)

    def test_uninstall_skips_modified_files_but_removes_verified_files(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        modified = self.target / "shell.qml"
        modified.write_text("user-edited shell\n", encoding="utf-8")

        result = self.run_installer(args=("--uninstall",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Skipping modified managed file", result.stderr)
        self.assertEqual(modified.read_text(encoding="utf-8"), "user-edited shell\n")
        self.assertTrue((self.target / ".orbyte-managed-files").is_file())
        for filename in MANAGED_FILES[1:]:
            self.assertFalse((self.target / filename).exists(), filename)

    def test_uninstall_preserves_symlinked_managed_path_and_target(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        outside = self.temp_root / "outside-user-file.txt"
        outside.write_text("external user data\n", encoding="utf-8")
        shell = self.target / "shell.qml"
        shell.unlink()
        shell.symlink_to(outside)

        result = self.run_installer(args=("--uninstall",))
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(shell.is_symlink())
        self.assertEqual(outside.read_text(encoding="utf-8"), "external user data\n")
        self.assertTrue((self.target / ".orbyte-managed-files").is_file())

    def test_uninstall_fails_closed_for_missing_or_invalid_manifests(self) -> None:
        cases = (
            "missing",
            "corrupt",
            "duplicate",
            "incomplete",
            "bad-hash",
            "traversal",
        )
        for case in cases:
            with self.subTest(case=case):
                xdg = self.temp_root / f"xdg-{case}"
                xdg.mkdir()
                env = {"XDG_CONFIG_HOME": str(xdg)}
                installed = self.run_installer(env=env)
                self.assertEqual(installed.returncode, 0, installed.stderr)
                target = xdg / "quickshell" / "pocket-dots"
                manifest = target / ".orbyte-managed-files"
                lines = manifest.read_text(encoding="utf-8").splitlines()
                if case == "missing":
                    manifest.unlink()
                elif case == "corrupt":
                    lines[0] = "unknown-manifest-v9"
                    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
                elif case == "duplicate":
                    lines.insert(2, lines[1])
                    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
                elif case == "incomplete":
                    lines.pop()
                    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
                elif case == "bad-hash":
                    digest_part, path_part = lines[1].split("  ", maxsplit=1)
                    lines[1] = f"not-a-hash  {path_part}"
                    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
                    self.assertNotEqual(digest_part, "not-a-hash")
                else:
                    digest_part, _ = lines[1].split("  ", maxsplit=1)
                    lines[1] = f"{digest_part}  ../outside"
                    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")

                before = tree_snapshot(target)
                result = self.run_installer(env=env, args=("--uninstall",))
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(tree_snapshot(target), before)

    def test_v1_manifest_is_never_uninstalled_without_hashes(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        manifest = self.target / ".orbyte-managed-files"
        manifest.write_text(
            "\n".join(("orbyte-managed-files-v1", *MANAGED_FILES)) + "\n",
            encoding="utf-8",
        )
        original_files = tree_snapshot(self.target)

        result = self.run_installer(args=("--uninstall",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("v1 ownership records contain no content hashes", result.stderr)
        self.assertEqual(tree_snapshot(self.target), original_files)

    def test_v1_migration_requires_confirmation_and_replaces_only_managed_files(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        manifest = self.target / ".orbyte-managed-files"
        manifest.write_text(
            "\n".join(("orbyte-managed-files-v1", *MANAGED_FILES)) + "\n",
            encoding="utf-8",
        )
        changed = self.target / "shell.qml"
        changed.write_text("user edit to old v1 file\n", encoding="utf-8")
        legacy = self.target / "config" / "settings.json"
        legacy.write_text('{"preserve":"legacy"}\n', encoding="utf-8")
        legacy_digest = digest(legacy)
        settings = self.xdg / "pocket-dots" / "settings.json"
        settings.parent.mkdir(parents=True)
        settings.write_text('{"preserve":"destination"}\n', encoding="utf-8")
        settings_digest = digest(settings)
        before = tree_snapshot(self.target)

        declined = self.run_installer()
        self.assertNotEqual(declined.returncode, 0)
        self.assertIn("ownership migration was not confirmed", declined.stderr)
        self.assertEqual(tree_snapshot(self.target), before)

        migrated = self.run_installer(input_text="yes\n")
        self.assertEqual(migrated.returncode, 0, migrated.stderr)
        self.assertIn("explicit packaged-file ownership migration", migrated.stdout)
        self.assertEqual(changed.read_bytes(), (ROOT / "shell.qml").read_bytes())
        self.assertEqual(legacy.read_text(encoding="utf-8"), '{"preserve":"legacy"}\n')
        self.assertEqual(digest(legacy), legacy_digest)
        self.assertEqual(digest(settings), settings_digest)
        self.assertTrue(manifest.read_text(encoding="utf-8").startswith(
            "orbyte-managed-files-v2\n"
        ))

    def test_upgrade_refuses_to_overwrite_a_modified_v2_file(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        shell = self.target / "shell.qml"
        shell.write_text("unapproved user edit\n", encoding="utf-8")
        before = tree_snapshot(self.target)

        result = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("managed file has changed since installation", result.stderr)
        self.assertEqual(tree_snapshot(self.target), before)

    def test_existing_user_autostart_conflict_is_never_overwritten(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"
        entry.parent.mkdir(parents=True)
        entry.write_text("user-owned entry\n", encoding="utf-8")
        before = digest(entry)

        result = self.run_installer(args=("--enable-autostart",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to overwrite or claim it", result.stderr)
        self.assertEqual(digest(entry), before)
        self.assertFalse((self.target / ".orbyte-autostart-managed").exists())

    def test_autostart_is_opt_in_and_uses_custom_xdg_path(self) -> None:
        custom_xdg = self.temp_root / "custom-xdg-autostart"
        custom_xdg.mkdir()
        env = {"XDG_CONFIG_HOME": str(custom_xdg)}
        installed = self.run_installer(env=env)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        target = custom_xdg / "quickshell" / "pocket-dots"
        entry = custom_xdg / "autostart" / "pocket-dots.desktop"
        metadata = target / ".orbyte-autostart-managed"
        self.assertFalse(entry.exists())

        enabled = self.run_installer(env=env, args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        self.assertTrue(entry.is_file())
        contents = entry.read_text(encoding="utf-8")
        self.assertIn(
            "Exec=/usr/bin/qs --no-duplicate --config pocket-dots --daemonize",
            contents,
        )
        record = metadata.read_text(encoding="utf-8").splitlines()
        self.assertEqual(record[0], "orbyte-autostart-managed-v1")
        self.assertEqual(record[1], digest(entry))

        repeated = self.run_installer(env=env, args=("--enable-autostart",))
        self.assertEqual(repeated.returncode, 0, repeated.stderr)
        self.assertIn("already enabled", repeated.stdout)

    def test_disable_autostart_preserves_runtime_files(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        enabled = self.run_installer(args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"

        disabled = self.run_installer(args=("--disable-autostart",))
        self.assertEqual(disabled.returncode, 0, disabled.stderr)
        self.assertFalse(entry.exists())
        self.assertFalse((self.target / ".orbyte-autostart-managed").exists())
        self.assertTrue((self.target / "shell.qml").is_file())

        repeated = self.run_installer(args=("--disable-autostart",))
        self.assertEqual(repeated.returncode, 0, repeated.stderr)

    def test_modified_and_unowned_autostart_entries_are_preserved(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        enabled = self.run_installer(args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"
        entry.write_text(entry.read_text(encoding="utf-8") + "# user edit\n", encoding="utf-8")
        modified = digest(entry)

        disabled = self.run_installer(args=("--disable-autostart",))
        self.assertNotEqual(disabled.returncode, 0)
        self.assertEqual(digest(entry), modified)
        self.assertTrue((self.target / ".orbyte-autostart-managed").is_file())

        (self.target / ".orbyte-autostart-managed").unlink()
        unowned = digest(entry)
        preserved = self.run_installer(args=("--disable-autostart",))
        self.assertEqual(preserved.returncode, 0, preserved.stderr)
        self.assertEqual(digest(entry), unowned)

    def test_autostart_symlink_is_preserved(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        enabled = self.run_installer(args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"
        outside = self.temp_root / "outside-desktop-entry.txt"
        outside.write_text("external user data\n", encoding="utf-8")
        entry.unlink()
        entry.symlink_to(outside)

        disabled = self.run_installer(args=("--disable-autostart",))
        self.assertNotEqual(disabled.returncode, 0)
        self.assertTrue(entry.is_symlink())
        self.assertEqual(outside.read_text(encoding="utf-8"), "external user data\n")

    def test_uninstall_removes_only_verified_orbyte_autostart(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        enabled = self.run_installer(args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"
        legacy = self.target / "config" / "settings.json"
        legacy_digest = digest(legacy)

        removed = self.run_installer(args=("--uninstall",))
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertFalse(entry.exists())
        self.assertFalse((self.target / ".orbyte-autostart-managed").exists())
        self.assertEqual(digest(legacy), legacy_digest)

    def test_uninstall_preserves_unowned_user_autostart(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        entry = self.xdg / "autostart" / "pocket-dots.desktop"
        entry.parent.mkdir(parents=True)
        entry.write_text("user-owned entry\n", encoding="utf-8")
        before = digest(entry)

        removed = self.run_installer(args=("--uninstall",))
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertEqual(digest(entry), before)
        self.assertFalse((self.target / "shell.qml").exists())

    def test_uninstall_recovers_interrupted_update_before_removing_files(self) -> None:
        source = self.copy_source("recovery-release")
        installed = self.run_installer(source)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        with (source / "shell.qml").open("a", encoding="utf-8") as shell:
            shell.write("\n// interrupted update fixture\n")

        bin_dir, flag = self.make_mv_wrapper("kill")
        interrupted = self.run_installer(
            source,
            env={
                "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
                "ORBYTE_TEST_TARGET": str(self.target),
                "ORBYTE_TEST_MV_FLAG": str(flag),
                "ORBYTE_TEST_MV_COUNT": str(self.temp_root / "mv-uninstall.count"),
                "ORBYTE_TEST_MV_MODE": "kill",
            },
        )
        self.assertEqual(interrupted.returncode, -signal.SIGKILL)
        self.assertTrue(
            (self.xdg / "quickshell" / ".pocket-dots.install-transaction").exists()
        )

        removed = self.run_installer(args=("--uninstall",))
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertIn("Recovering interrupted Orbyte installation", removed.stdout)
        self.assertFalse((self.target / "shell.qml").exists())
        self.assertTrue((self.target / "config" / "settings.json").exists())
        self.assert_no_transaction_leftovers()

    def test_uninstall_refuses_malformed_recovery_state(self) -> None:
        installed = self.run_installer()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        transaction = self.xdg / "quickshell" / ".pocket-dots.install-transaction"
        transaction.mkdir()
        (transaction / "marker").write_text(
            "orbyte-install-transaction-v1\n", encoding="utf-8"
        )
        (transaction / "phase").write_text("unknown-phase\n", encoding="utf-8")
        before = tree_snapshot(self.target)

        result = self.run_installer(args=("--uninstall",))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(tree_snapshot(self.target), before)
        self.assertTrue(transaction.is_dir())

    def test_partial_install_without_manifest_is_preserved(self) -> None:
        self.target.mkdir(parents=True)
        partial = self.target / "shell.qml"
        partial.write_text("partial user data\n", encoding="utf-8")
        unrelated = self.target / "notes" / "keep.txt"
        unrelated.parent.mkdir()
        unrelated.write_text("keep\n", encoding="utf-8")
        before = tree_snapshot(self.target)

        result = self.run_installer(args=("--uninstall",))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ownership manifest is missing", result.stderr)
        self.assertEqual(tree_snapshot(self.target), before)

    def test_home_fallback_is_used_for_install_and_autostart(self) -> None:
        env = {"XDG_CONFIG_HOME": ""}
        installed = self.run_installer(env=env)
        self.assertEqual(installed.returncode, 0, installed.stderr)
        fallback = self.home / ".config"
        self.assertTrue((fallback / "quickshell" / "pocket-dots" / "shell.qml").is_file())

        enabled = self.run_installer(env=env, args=("--enable-autostart",))
        self.assertEqual(enabled.returncode, 0, enabled.stderr)
        self.assertTrue((fallback / "autostart" / "pocket-dots.desktop").is_file())


if __name__ == "__main__":
    unittest.main(verbosity=2)
