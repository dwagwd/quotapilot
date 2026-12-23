import importlib.util
from pathlib import Path
import tempfile
import json
import os
import subprocess
import sys
import unittest

spec = importlib.util.spec_from_file_location('bridge', Path(__file__).parents[1] / 'provider_bridge.py')
b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)

class ProviderTests(unittest.TestCase):
    def test_claude_uses_quota_not_context(self):
        s = b.normalize('claude', {'session_id': 'test', 'context_window': {'used_percentage': 99},
            'rate_limits': {'five_hour': {'used_percentage': 25, 'resets_at': 12345}, 'seven_day': {'used_percentage': 5}}}, now=100)
        self.assertEqual(s['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']['usedPercent'], 25)
        self.assertNotEqual(s['account'], 'test')
        other = b.normalize('claude', {'session_id': 'other'}, now=100)
        self.assertNotEqual(s['account'], other['account'])
    def test_a_status_line_run_without_rate_limits_keeps_the_last_real_snapshot(self):
        # Claude Code only includes rate_limits after the first API response of a session.
        with tempfile.TemporaryDirectory() as d:
            directory = Path(d)
            real = b.normalize('claude', {'session_id': 's', 'rate_limits': {'five_hour': {'used_percentage': 40, 'resets_at': 9999999999}}}, now=100)
            b.write_snapshot(real, directory)
            empty = b.normalize('claude', {'session_id': 's', 'context_window': {'used_percentage': 3}}, now=200)
            self.assertEqual(empty['limits']['rateLimitsByLimitId'], {})
            b.write_snapshot(empty, directory)
            kept = json.loads((directory / 'claude.json').read_text())
            self.assertEqual(kept['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']['usedPercent'], 40)
            self.assertEqual(kept['updatedAt'], 100)
            b.write_snapshot(empty, directory / 'fresh')   # nothing real was ever written: no file at all
            self.assertFalse((directory / 'fresh' / 'claude.json').exists())
    def test_official_status_line_field_names(self):
        s = b.normalize('claude', {'session_id': 's', 'rate_limits': {
            'five_hour': {'used_percentage': 23.5, 'resets_at': 1738425600}, 'seven_day': {'used_percentage': 41.2, 'resets_at': 1738857600}}}, now=100)
        five = s['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']
        self.assertEqual((five['usedPercent'], five['resetsAt'], five['windowDurationMins']), (23.5, 1738425600, 300))
        self.assertEqual(s['limits']['rateLimitsByLimitId']['claude:seven_day']['primary']['windowDurationMins'], 10080)
    def test_antigravity_fraction_and_iso_reset(self):
        s = b.normalize('antigravity', {'email': 'test@example.invalid', 'plan_tier': 'Pro', 'quota': {
            'gemini-weekly': {'remaining_fraction': 0.75, 'reset_time': '2026-09-15T00:00:00Z'}}}, now=100)
        w = s['limits']['rateLimitsByLimitId']['antigravity:gemini-weekly']['primary']
        self.assertEqual(w['usedPercent'], 25)
        self.assertGreater(w['resetsAt'], 100)
        self.assertIsNone(w['windowDurationMins'])
        self.assertNotIn('email', s)
    def test_antigravity_documented_alternative_fields(self):
        s = b.normalize('antigravity', {'email': 'a@example.invalid', 'quota': {
            'a': {'remaining_amount': 30, 'limit_amount': 120, 'reset_in_seconds': 3600},
            'b': {'remaining_amount': 0.5}}}, now=1000)
        a = s['limits']['rateLimitsByLimitId']['antigravity:a']['primary']
        self.assertEqual((a['usedPercent'], a['resetsAt']), (75, 4600))
        b_window = s['limits']['rateLimitsByLimitId']['antigravity:b']['primary']
        self.assertIsNone(b_window['usedPercent'])
        self.assertEqual(b_window['remainingAmount'], 0.5)
    def test_antigravity_disabled_bucket_replaces_previous_headroom(self):
        with tempfile.TemporaryDirectory() as d:
            directory = Path(d)
            connected = {'session_id': 'synthetic', 'quota': {'weekly': {'remaining_fraction': 0.9}}}
            b.write_snapshot(b.normalize('antigravity', connected, now=100), directory)
            connected['quota']['weekly'] = {'disabled': True, 'remaining_fraction': 1}
            snapshot = b.normalize('antigravity', connected, now=200)
            b.write_snapshot(snapshot, directory)
            saved = json.loads((directory / 'antigravity.json').read_text())
            self.assertEqual(saved['updatedAt'], 200)
            self.assertEqual(saved['quotaSchemaVersion'], 2)
            bucket = saved['limits']['rateLimitsByLimitId']['antigravity:weekly']
            self.assertTrue(bucket['disabled'])
            self.assertIsNone(bucket['primary']['usedPercent'])
    def test_antigravity_amount_without_total_is_saved_as_a_count(self):
        with tempfile.TemporaryDirectory() as d:
            directory = Path(d)
            data = {'session_id': 'synthetic', 'quota': {'weekly': {'remaining_amount': 1}}}
            b.write_snapshot(b.normalize('antigravity', data, now=100), directory)
            saved = json.loads((directory / 'antigravity.json').read_text())
            window = saved['limits']['rateLimitsByLimitId']['antigravity:weekly']['primary']
            self.assertIsNone(window['usedPercent'])
            self.assertEqual(window['remainingAmount'], 1)
    def test_state_directory_is_per_os(self):
        d = str(b.state_dir())
        if sys.platform == 'darwin': self.assertTrue(d.endswith('Library/Application Support/QuotaPilot'))
        elif sys.platform.startswith('win'): self.assertTrue(d.endswith('QuotaPilot'))
        else: self.assertTrue(d.endswith('quotapilot'))
    def test_missing_and_invalid_never_become_zero(self):
        for value in (None, -1, 101, True):
            s = b.normalize('claude', {'session_id': 'test', 'rate_limits': {'five_hour': {'used_percentage': value}}})
            self.assertIsNone(s['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']['usedPercent'])
        with self.assertRaises(ValueError): b.normalize('claude', {})
    def test_cursor_spend_scope_exact_member_and_cap_change(self):
        data = {'subscriptionCycleStart': 100, 'teamMemberSpend': [
            {'email': 'a@example.invalid', 'spendCents': 2500, 'overallSpendCents': 6000, 'effectivePerUserLimitDollars': 100}]}
        a = b.normalize('cursor', data, identity='a@example.invalid')
        self.assertEqual(a['limits']['rateLimitsByLimitId']['cursor:spend']['primary']['usedPercent'], 25)
        self.assertIsNone(a['limits']['rateLimitsByLimitId']['cursor:spend']['primary']['resetsAt'])
        data['subscriptionCycleStart'] = 200
        self.assertEqual(a['limits']['rateLimitsByLimitId']['cursor:spend']['limitName'], 'Grok Build · on-demand spend cap')
        self.assertNotEqual(a['account'], b.normalize('cursor', data, identity='a@example.invalid')['account'])
        with self.assertRaises(ValueError): b.normalize('cursor', data, identity='missing@example.invalid')
        data['teamMemberSpend'][0]['spendCents'] = 25000
        over = b.normalize('cursor', data, identity='a@example.invalid')['limits']['rateLimitsByLimitId']['cursor:spend']
        self.assertEqual(over['primary']['usedPercent'], 100)
        self.assertIn('exceeded', over['limitName'])
    def test_installer_preserves_existing_command_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder) / '.claude'; base.mkdir()
            original = {'statusLine': {'type': 'command', 'command': "printf original-status", 'padding': 2}, 'unrelated': True}
            config = base / 'settings.json'; config.write_text(json.dumps(original))
            env = dict(os.environ, HOME=folder)
            installer = Path(__file__).parents[1] / 'setup-provider.py'
            for _ in range(2):
                subprocess.run([sys.executable, str(installer), 'claude'], env=env, capture_output=True, check=True)
            installed = json.loads(config.read_text())
            self.assertTrue(installed['unrelated'])
            self.assertEqual(installed['statusLine']['padding'], 2)
            backups = list(base.glob('settings.json.usage-widget-backup-*'))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].stat().st_mode & 0o777, 0o600)
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            self.assertEqual(json.loads(backups[0].read_text()), original)
            self.assertEqual(list(base.glob('.usage-widget-*')), [])
            result = subprocess.run(installed['statusLine']['command'], shell=True, env=env,
                input=json.dumps({'session_id': 'test', 'rate_limits': {'five_hour': {'used_percentage': 10, 'resets_at': 9999999999}}}), text=True, capture_output=True, check=True)
            self.assertEqual(result.stdout, 'original-status')
            self.assertTrue((Path(folder) / 'Library/Application Support/QuotaPilot/providers/claude.json').exists())
    def test_antigravity_cli_installer_end_to_end_with_documented_payload(self):
        # Only the Antigravity CLI folder (~/.gemini/antigravity-cli) is used; the desktop app's ~/.gemini/antigravity and
        # ~/.gemini/config are never touched.
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            (home / '.gemini/antigravity').mkdir(parents=True); (home / '.gemini/config').mkdir()
            (home / '.gemini/config/config.json').write_text('{"userSettings":{}}')
            cli = home / '.gemini/antigravity-cli'; cli.mkdir()
            (cli / 'settings.json').write_text(json.dumps({'model': 'x'}))
            env = dict(os.environ, HOME=folder, USERPROFILE=folder, LOCALAPPDATA=str(home / 'AppData/Local'), XDG_STATE_HOME=str(home / 'state'))
            installer = Path(__file__).parents[1] / 'setup-provider.py'
            subprocess.run([sys.executable, str(installer), 'antigravity'], env=env, capture_output=True, check=True)
            command = json.loads((cli / 'settings.json').read_text())['statusLine']['command']
            payload = {'email': 'a@example.invalid', 'plan_tier': 'Pro', 'quota': {
                'pro': {'remaining_fraction': 0.25, 'reset_in_seconds': 3600},
                'flash': {'remaining_amount': 40}, 'off': {'disabled': True}}}
            subprocess.run(command, shell=True, env=env, input=json.dumps(payload), text=True, capture_output=True, check=True)
            written = next(home.rglob('providers/antigravity.json'))
            snapshot = json.loads(written.read_text())
            self.assertEqual(snapshot['quotaSchemaVersion'], 2)
            buckets = snapshot['limits']['rateLimitsByLimitId']
            self.assertEqual(buckets['antigravity:pro']['primary']['usedPercent'], 75)
            self.assertEqual(buckets['antigravity:flash']['primary']['remainingAmount'], 40)
            self.assertTrue(buckets['antigravity:off']['disabled'])
            self.assertEqual(json.loads((home / '.gemini/config/config.json').read_text()), {'userSettings': {}})
    def test_private_atomic_snapshot(self):
        with tempfile.TemporaryDirectory() as folder:
            s = b.normalize('claude', {'session_id': 'test', 'rate_limits': {'five_hour': {'used_percentage': 10}}}, now=100)
            b.write_snapshot(s, Path(folder))
            self.assertEqual((Path(folder)/'claude.json').stat().st_mode & 0o777, 0o600)
            self.assertEqual(len(list(Path(folder).iterdir())), 1)

    def test_all_none_percentages_do_not_overwrite_a_real_snapshot(self):
        with tempfile.TemporaryDirectory() as d:
            directory = Path(d)
            b.write_snapshot(b.normalize('claude', {'session_id': 's', 'rate_limits': {'five_hour': {'used_percentage': 40, 'resets_at': 9999999999}}}, now=100), directory)
            junk = b.normalize('claude', {'session_id': 's', 'rate_limits': {'five_hour': {'used_percentage': 'x'}, 'seven_day': {}}}, now=200)
            self.assertIsNone(junk['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']['usedPercent'])
            b.write_snapshot(junk, directory)
            kept = json.loads((directory / 'claude.json').read_text())
        self.assertEqual(kept['limits']['rateLimitsByLimitId']['claude:five_hour']['primary']['usedPercent'], 40)

def load_installer():
    spec = importlib.util.spec_from_file_location('installer', Path(__file__).parents[1] / 'setup-provider.py')
    module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
    return module

class InstallerWindowsPathTests(unittest.TestCase):
    def test_quoted_windows_path_with_spaces(self):
        i = load_installer()
        command = '"C:\\Python 3\\python.exe" "C:\\Users\\John Smith\\AppData\\Local\\QuotaPilot\\bridges\\claude-statusline.py"'
        self.assertEqual(str(i.previous_bridge(command, posix=False)), 'C:\\Users\\John Smith\\AppData\\Local\\QuotaPilot\\bridges\\claude-statusline.py')
    def test_unquoted_windows_path(self):
        i = load_installer()
        p = i.previous_bridge('py C:\\Users\\jo\\QuotaPilot\\bridges\\claude-statusline.py', posix=False)
        self.assertTrue(str(p).endswith('claude-statusline.py'))
        self.assertNotIn('"', str(p))
    def test_posix_and_no_match(self):
        i = load_installer()
        self.assertEqual(i.previous_bridge("'/usr/bin/python3' '/Users/a b/bridges/claude-statusline.py'", posix=True), Path('/Users/a b/bridges/claude-statusline.py'))
        self.assertIsNone(i.previous_bridge('printf original', posix=True))
        self.assertIsNone(i.previous_bridge(None, posix=False))
    def test_unreadable_old_wrapper_aborts_and_keeps_config(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder) / '.claude'; base.mkdir()
            env = dict(os.environ, HOME=folder, USERPROFILE=folder)
            installer = Path(__file__).parents[1] / 'setup-provider.py'
            subprocess.run([sys.executable, str(installer), 'claude'], env=env, capture_output=True, check=True)
            config = base / 'settings.json'
            command = json.loads(config.read_text())['statusLine']['command']
            script = Path(__import__('shlex').split(command)[-1])
            script.write_text('garbage without an original\n')
            old = config.read_text()
            moved = base / 'settings.json'
            data = json.loads(old); data['statusLine']['command'] = command + ' '  # force a reinstall path
            moved.write_text(json.dumps(data))
            result = subprocess.run([sys.executable, str(installer), 'claude'], env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(script.read_text(), 'garbage without an original\n')

class InstallerStatusLineSafetyTests(unittest.TestCase):
    """Astra review finding 4: an existing non-command status line is never replaced, and a concurrent edit is never lost."""
    def run_installer(self, folder, provider='antigravity'):
        env = dict(os.environ, HOME=folder, USERPROFILE=folder, LOCALAPPDATA=str(Path(folder) / 'AppData/Local'), XDG_STATE_HOME=str(Path(folder) / 'state'))
        installer = Path(__file__).parents[1] / 'setup-provider.py'
        return subprocess.run([sys.executable, str(installer), provider], env=env, capture_output=True, text=True)

    def settings(self, folder, content):
        base = Path(folder) / '.gemini/antigravity-cli'; base.mkdir(parents=True)
        (base / 'settings.json').write_text(content)
        return base / 'settings.json'

    def test_status_line_false_is_left_alone(self):
        for value in ('false', 'null', '"off"', '[]', '0'):
            with tempfile.TemporaryDirectory() as folder:
                config = self.settings(folder, '{"model": "x", "statusLine": %s}' % value)
                before = config.read_text()
                result = self.run_installer(folder)
                self.assertNotEqual(result.returncode, 0, value)
                self.assertEqual(config.read_text(), before, value)
                self.assertEqual(list(config.parent.glob('settings.json.usage-widget-backup-*')), [])

    def test_empty_object_and_absent_field_are_free(self):
        for content in ('{"model": "x"}', '{"statusLine": {}}'):
            with tempfile.TemporaryDirectory() as folder:
                config = self.settings(folder, content)
                result = self.run_installer(folder)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(config.read_text())['statusLine']['type'], 'command')

    def test_a_concurrent_edit_aborts_without_writing(self):
        with tempfile.TemporaryDirectory() as folder:
            config = self.settings(folder, '{"model": "x"}')
            old_home = os.environ.get('HOME')
            os.environ['HOME'] = folder; os.environ['USERPROFILE'] = folder
            os.environ['XDG_STATE_HOME'] = str(Path(folder) / 'state'); os.environ['LOCALAPPDATA'] = str(Path(folder) / 'AppData/Local')
            i = load_installer()
            real = i.time.time_ns
            def edit_then_stamp():
                config.write_text('{"model": "x", "theme": "edited meanwhile"}')
                return real()
            i.time.time_ns = edit_then_stamp
            old_argv = sys.argv; sys.argv = ['setup-provider.py', 'antigravity']
            try:
                with self.assertRaises(SystemExit) as caught:
                    i.main()
                self.assertIn('changed', str(caught.exception))
            finally:
                i.time.time_ns = real; sys.argv = old_argv
                if old_home is not None: os.environ['HOME'] = old_home
            self.assertEqual(json.loads(config.read_text()), {'model': 'x', 'theme': 'edited meanwhile'})

    def test_an_edit_while_the_temporary_file_is_written_aborts_without_writing(self):
        with tempfile.TemporaryDirectory() as folder:
            config = self.settings(folder, '{"model": "x"}')
            old_home = os.environ.get('HOME')
            os.environ['HOME'] = folder; os.environ['USERPROFILE'] = folder
            os.environ['XDG_STATE_HOME'] = str(Path(folder) / 'state'); os.environ['LOCALAPPDATA'] = str(Path(folder) / 'AppData/Local')
            i = load_installer()
            real = os.fsync
            def edit_then_sync(fd):
                config.write_text('{"model": "x", "theme": "edited late"}')
                return real(fd)
            os.fsync = edit_then_sync
            old_argv = sys.argv; sys.argv = ['setup-provider.py', 'antigravity']
            try:
                with self.assertRaises(SystemExit) as caught:
                    i.main()
                self.assertIn('changed', str(caught.exception))
            finally:
                os.fsync = real; sys.argv = old_argv
                if old_home is not None: os.environ['HOME'] = old_home
            self.assertEqual(json.loads(config.read_text()), {'model': 'x', 'theme': 'edited late'})
            self.assertEqual(list(Path(folder).rglob('.usage-widget-*')), [], 'no temporary file is left behind')

if __name__ == '__main__': unittest.main()
