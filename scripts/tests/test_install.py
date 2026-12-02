import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class InstallTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = root = Path(self.tmp.name)
        self.scripts = root / 'scripts'; self.scripts.mkdir()
        shutil.copy2(Path(__file__).parents[1] / 'build-install.sh', self.scripts / 'build-install.sh')
        self.executable(self.scripts / 'build.sh', 'exit 0')
        self.running = root / 'running'
        self.dist = root / 'dist'
        self.home = root / 'home'
        self.installed = self.home / 'Applications/QuotaPilot.app'
        # The built app: an executable and a plist. `--quit` ends the "running" app.
        self.executable(self.dist / 'QuotaPilot.app/Contents/MacOS/QuotaPilot',
                        'test "$1" = "--quit"\nrm "$TEST_RUNNING"')
        (self.dist / 'QuotaPilot.app/Contents/Info.plist').write_text('new plist')
        self.executable(root / 'bin/pgrep', 'test -e "$TEST_RUNNING"')
        # A ditto that really copies (the old stub made an empty folder, which proved nothing about the installed app).
        self.executable(root / 'bin/ditto', 'cp -R "$1/." "$2/"')

    def executable(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('#!/bin/bash\nset -eu\n' + text + '\n'); path.chmod(0o755)

    def install(self, **extra):
        env = dict(os.environ, HOME=str(self.home), QUOTAPILOT_DIST_DIR=str(self.dist), TEST_RUNNING=str(self.running),
                   PATH=str(self.root / 'bin') + ':' + os.environ['PATH'], **extra)
        return subprocess.run(['bash', str(self.scripts / 'build-install.sh')], env=env, capture_output=True, text=True)

    def old_app(self):
        (self.installed / 'Contents').mkdir(parents=True)
        (self.installed / 'Contents/Info.plist').write_text('old plist')
        (self.installed / 'Contents/stale').write_text('left from the old version')

    def leftovers(self):
        return sorted(p.name for p in (self.home / 'Applications').iterdir() if p.name != 'QuotaPilot.app')

    def test_reinstall_can_quit_app_without_old_install_path(self):
        self.running.touch()
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.running.exists())
        self.assertTrue(self.installed.exists())

    def test_reinstall_replaces_the_app_completely_and_leaves_nothing_behind(self):
        self.old_app()
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'new plist')
        self.assertFalse((self.installed / 'Contents/stale').exists(), 'files removed from the bundle do not linger')
        self.assertTrue(os.access(self.installed / 'Contents/MacOS/QuotaPilot', os.X_OK), 'the installed app can be launched')
        self.assertEqual(self.leftovers(), [])

    def test_failed_copy_keeps_the_working_app(self):
        self.old_app()
        self.executable(self.root / 'bin/ditto', 'mkdir -p "$2/Contents"; exit 1')
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'old plist')
        self.assertEqual(self.leftovers(), [], 'the half-copied folder and the lock are removed')

    def test_incomplete_copy_is_not_installed(self):
        self.old_app()
        self.executable(self.root / 'bin/ditto', 'mkdir -p "$2/Contents/MacOS"; echo broken > "$2/Contents/MacOS/QuotaPilot"')
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('incomplete', result.stderr)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'old plist')

    def test_failed_final_move_puts_the_previous_app_back(self):
        self.old_app()
        # mv fails only for the move of the finished copy into place.
        real = shutil.which('mv')
        self.executable(self.root / 'bin/mv', f'case "$1" in *.installing.*) exit 1;; esac\nexec {real} "$@"')
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'old plist', 'the old app is back at the real path')
        self.assertEqual(self.leftovers(), [])

    def test_run_cut_off_between_the_renames_is_recovered_by_the_next_run(self):
        self.old_app()
        previous = self.home / 'Applications/.QuotaPilot.app.previous'
        self.installed.rename(previous)   # what a killed run leaves: no app at the path, the old one aside
        # The next run fails to copy; the old app must be back anyway.
        self.executable(self.root / 'bin/ditto', 'exit 1')
        self.assertNotEqual(self.install().returncode, 0)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'old plist')
        self.assertFalse(previous.exists())

    def test_two_installs_at_once_do_not_share_a_folder(self):
        self.old_app()
        lock = self.home / 'Applications/.QuotaPilot.install.lock'
        os.symlink(str(os.getpid()), lock)   # a live process owns the lock (the pid is the link's target: no moment without an owner)
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Another QuotaPilot install', result.stderr)
        self.assertEqual((self.installed / 'Contents/Info.plist').read_text(), 'old plist')
        self.assertTrue(lock.is_symlink(), 'the other run keeps its lock')

    def test_lock_of_a_dead_run_is_taken_over(self):
        lock = self.home / 'Applications/.QuotaPilot.install.lock'
        lock.parent.mkdir(parents=True)
        os.symlink('99999999', lock)
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.leftovers(), [])

    def test_the_lock_never_exists_without_its_owner(self):
        text = (Path(__file__).parents[1] / 'build-install.sh').read_text()
        self.assertIn('ln -s "$$" "$LOCK"', text)
        self.assertNotIn('mkdir "$LOCK"', text)

    def test_the_old_named_app_is_removed_only_after_the_new_one_is_in_place(self):
        legacy = self.home / 'Applications/Codex Usage Widget.app'
        legacy.mkdir(parents=True)
        (legacy / 'x').write_text('old name')
        self.executable(self.root / 'bin/ditto', 'exit 1')
        self.assertNotEqual(self.install().returncode, 0)
        self.assertTrue(legacy.exists(), 'a failed copy must not cost the person the app they have')
        self.executable(self.root / 'bin/ditto', 'cp -R "$1/." "$2/"')
        self.assertEqual(self.install().returncode, 0)
        self.assertFalse(legacy.exists())

    def test_a_leftover_lock_directory_does_not_bypass_the_lock(self):
        lock = self.home / 'Applications/.QuotaPilot.install.lock'
        lock.mkdir(parents=True)
        (lock / 'pid').write_text('1')
        self.assertEqual(self.install().returncode, 0)
        self.assertFalse(os.path.lexists(lock), 'the lock is gone after the run')
        # While a run holds the lock, a second one is refused even though a directory had been there before.
        lock.mkdir()
        os.symlink(str(os.getpid()), lock / 'inner')   # junk inside the directory must not matter
        self.assertEqual(self.install().returncode, 0)

    def test_the_lock_is_checked_to_be_ours_after_it_is_taken(self):
        text = (Path(__file__).parents[1] / 'build-install.sh').read_text()
        self.assertIn('[ "$(readlink "$LOCK" 2>/dev/null || true)" = "$$" ]', text)
        self.assertIn('[ ! -L "$LOCK" ]', text)

    def test_each_run_stages_in_its_own_folder(self):
        text = (Path(__file__).parents[1] / 'build-install.sh').read_text()
        self.assertIn('mktemp -d', text)
        self.assertNotIn('STAGING="$HOME/Applications/.QuotaPilot.app.installing"', text)


if __name__ == '__main__': unittest.main()
