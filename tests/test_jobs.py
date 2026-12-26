import datetime as dt
import importlib.util
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = REPO_ROOT / "scripts" / "oo-jobs.py"


def load_module():
    spec = importlib.util.spec_from_file_location("oo_jobs", SCRIPT_PATH)
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    return mod


class TestOoJobs(unittest.TestCase):
    def setUp(self):
        self.mod = load_module()

    def test_cron_parse_and_match(self):
        parsed = self.mod.parse_cron("0 9 * * 1-5")
        # Monday 2026-12-21 09:00
        self.assertTrue(self.mod.cron_matches(parsed, dt.datetime(2026, 12, 21, 9, 0)))
        # Sunday 2026-12-20 09:00
        self.assertFalse(self.mod.cron_matches(parsed, dt.datetime(2026, 12, 20, 9, 0)))
        # Sunday normalized from 7 -> 0
        sun = self.mod.parse_cron("30 10 * * 7")
        self.assertTrue(self.mod.cron_matches(sun, dt.datetime(2026, 12, 20, 10, 30)))

        # Vixie DOM/DOW OR when both restricted
        both = self.mod.parse_cron("0 8 15 * 1")
        self.assertTrue(self.mod.cron_matches(both, dt.datetime(2026, 12, 15, 8, 0)))  # Tuesday 15th
        self.assertTrue(self.mod.cron_matches(both, dt.datetime(2026, 12, 21, 8, 0)))  # Monday 21st
        self.assertFalse(self.mod.cron_matches(both, dt.datetime(2026, 12, 22, 8, 0)))  # Tuesday 22nd

    def test_cron_rejects_invalid(self):
        for bad in ["* * *", "60 * * * *", "* 24 * * *", "*/0 * * * *", "5-2 * * * *", "abc * * * *"]:
            with self.assertRaises(ValueError, msg=bad):
                self.mod.parse_cron(bad)
        feb30 = self.mod.parse_cron("0 0 30 2 *")
        self.assertIsNone(self.mod.next_cron_time(feb30, dt.datetime(2026, 1, 1, 0, 0)))

    def test_next_cron_time(self):
        parsed = self.mod.parse_cron("*/15 * * * *")
        nxt = self.mod.next_cron_time(parsed, dt.datetime(2026, 12, 20, 10, 7))
        self.assertEqual(nxt, dt.datetime(2026, 12, 20, 10, 15))

    def test_parse_duration(self):
        self.assertEqual(self.mod.parse_duration("30m"), 1800)
        self.assertEqual(self.mod.parse_duration("2h"), 7200)
        self.assertEqual(self.mod.parse_duration("1d"), 86400)
        with self.assertRaises(ValueError):
            self.mod.parse_duration("5x")

    def test_resolve_work_dir(self):
        self.mod.TERMUX = True
        self.assertEqual(self.mod.resolve_work_dir("/root/projects/demo"), "/root/projects/demo")
        self.assertEqual(self.mod.resolve_work_dir(str(Path.home() / "projects" / "app")), "/root/projects/app")
        with self.assertRaises(ValueError):
            self.mod.resolve_work_dir("/")
        with self.assertRaises(ValueError):
            self.mod.resolve_work_dir("/root/projects/../etc")

    def test_native_paths_and_stale_jobs(self):
        self.mod.TERMUX = False
        root = (Path.home() / "projects").resolve()
        self.assertEqual(self.mod.resolve_work_dir(str(root / "app")), str(root / "app"))
        with self.assertRaises(ValueError):
            self.mod.resolve_work_dir(str(root / ".." / "other"))
        self.assertTrue(self.mod.running({"running": True, "running_pid": os.getpid()}))
        self.assertFalse(self.mod.running({"running": True}))

    def test_resolve_prompt_rejects_missing_path(self):
        with self.assertRaises(ValueError):
            self.mod.resolve_prompt("./definitely-missing-prompt.md")
        with self.assertRaises(ValueError):
            self.mod.resolve_prompt("   ")

    def test_cli_end_to_end_with_stub(self):
        # Create temp dir inside /home/hihi in case /tmp is mounted noexec.
        with tempfile.TemporaryDirectory(dir=str(Path.home()), prefix=".tmp-jobs-test-") as td:
            tmp = Path(td)
            fake_bin = tmp / "bin"
            fake_bin.mkdir()
            capture_file = tmp / "captured.txt"
            stub = fake_bin / "proot-distro"
            stub.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                f"open({str(capture_file)!r}, 'w').write(json.dumps(sys.argv[1:]))\n"
                "print('stub pi ok')\n",
                encoding="utf-8",
            )
            stub.chmod(0o755)
            (fake_bin / "pkg").symlink_to("proot-distro")
            (fake_bin / "pi").symlink_to("proot-distro")

            prompt_file = tmp / "prompt.md"
            special_prompt = 'Check "quotes" and $(echo nope) and `tick`'
            prompt_file.write_text(special_prompt, encoding="utf-8")

            state_dir = tmp / "state"
            env = {
                "HOME": str(tmp),
                "TERMUX_VERSION": "test",
                "OO_STATE_DIR": str(state_dir),
                "PATH": f"{fake_bin}:{os.environ.get('PATH', '')}",
                "NO_COLOR": "1",
            }

            def run_cli(*args):
                return subprocess.run(
                    ["bash", str(REPO_ROOT / "bin/oo"), "jobs", *args],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )

            r1 = run_cli("add", "0 3 * * *", str(prompt_file), "--name", "nightly", "--model", "sonnet", "--no-start")
            self.assertEqual(r1.returncode, 0, r1.stderr)
            jid = r1.stdout.splitlines()[0].split()[2]

            r2 = run_cli("add", "--in", "30m", "Quick check", "--no-start")
            self.assertEqual(r2.returncode, 0, r2.stderr)

            r3 = run_cli("add", "--at", "23:59", "Evening check", "--no-start")
            self.assertEqual(r3.returncode, 0, r3.stderr)

            r_run = run_cli("run", jid)
            self.assertEqual(r_run.returncode, 0, r_run.stderr)

            import json
            captured_argv = json.loads(capture_file.read_text(encoding="utf-8"))
            self.assertEqual(captured_argv[:2], ["login", "debian"])
            self.assertIn(f"{tmp}/projects:/root/projects", captured_argv)
            self.assertIn("--print", captured_argv)
            self.assertIn("--model", captured_argv)
            self.assertEqual(captured_argv[-2], "--")
            self.assertEqual(captured_argv[-1], special_prompt)

            r_logs = run_cli("logs", jid)
            self.assertEqual(r_logs.returncode, 0, r_logs.stderr)
            self.assertIn("stub pi ok", r_logs.stdout)
            self.assertIn("exit=0", r_logs.stdout)
            self.assertNotIn("started: \n", r_logs.stdout)

            r_log_alias = run_cli("log", jid)
            self.assertEqual(r_log_alias.returncode, 0, r_log_alias.stderr)
            self.assertIn("stub pi ok", r_log_alias.stdout)

            r_sum = run_cli("summary")
            self.assertEqual(r_sum.returncode, 0, r_sum.stderr)
            self.assertIn("TOTAL=3", r_sum.stdout)
            self.assertIn("ENABLED=3", r_sum.stdout)

            store_mode = stat.S_IMODE((state_dir / "jobs.json").stat().st_mode)
            self.assertEqual(store_mode, 0o600)

            self.assertEqual(run_cli("disable", jid).returncode, 0)
            self.assertEqual(run_cli("enable", jid).returncode, 0)
            self.assertEqual(run_cli("rm", jid).returncode, 0)
            self.assertIn("TOTAL=2", run_cli("summary").stdout)

    def test_format_log_line_colors(self):
        os.environ["FORCE_COLOR"] = "1"
        try:
            hdr, in_h = self.mod.format_log_line("=== job abc123 (demo) ===", False)
            self.assertTrue(in_h)
            self.assertIn("\033[1;36m", hdr)
            meta, in_h = self.mod.format_log_line("started: 2026.12.21 01:27:03", in_h)
            self.assertTrue(in_h)
            self.assertIn("\033[34mstarted:\033[0m", meta)
            _, in_h = self.mod.format_log_line("", in_h)
            self.assertFalse(in_h)
            body, _ = self.mod.format_log_line("timeout: inside assistant output", in_h)
            self.assertEqual(body, "timeout: inside assistant output")
            ok_end, _ = self.mod.format_log_line("=== finished: 2026.12.21 01:27:13 | exit=0 | elapsed=10.0s ===", False)
            self.assertIn("\033[1;32m", ok_end)
            err_end, _ = self.mod.format_log_line("=== finished: 2026.12.21 01:27:13 | exit=1 | elapsed=2.0s ===", False)
            self.assertIn("\033[1;31m", err_end)
            err_line, _ = self.mod.format_log_line("ERROR: boom", False)
            self.assertIn("\033[1;31m", err_line)
        finally:
            os.environ.pop("FORCE_COLOR", None)

    def test_friendly_help_and_errors(self):
        env = {**os.environ, "NO_COLOR": "1"}
        r_help = subprocess.run([sys.executable, str(SCRIPT_PATH), "--help"], env=env, capture_output=True, text=True)
        self.assertEqual(r_help.returncode, 0)
        self.assertNotIn("runner              ", r_help.stdout)
        self.assertNotIn("summary             ", r_help.stdout)
        self.assertNotIn("SUPPRESS", r_help.stdout)
        self.assertNotIn("runner,", r_help.stdout)
        self.assertNotIn("summary}", r_help.stdout)

        r_bad = subprocess.run([sys.executable, str(SCRIPT_PATH), "bogus"], env=env, capture_output=True, text=True)
        self.assertEqual(r_bad.returncode, 2)
        self.assertIn("unknown command 'bogus'", r_bad.stderr)
        self.assertNotIn("runner", r_bad.stderr)
        self.assertNotIn("summary", r_bad.stderr)
        self.assertIn("oo jobs --help", r_bad.stderr)

        r_noid = subprocess.run([sys.executable, str(SCRIPT_PATH), "logs"], env=env, capture_output=True, text=True)
        self.assertEqual(r_noid.returncode, 2)
        self.assertIn("missing job id", r_noid.stderr)
        self.assertIn("oo jobs list", r_noid.stderr)


if __name__ == "__main__":
    unittest.main()
