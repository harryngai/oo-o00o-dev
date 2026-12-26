"""Exercise the public entry points in disposable homes without paid Pi calls or host services."""
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class TestPlatforms(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=Path.home(), prefix=".oo platform ")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.cli = ROOT / "bin/oo"
        self.env = {
            "PATH": f"{self.bin}:{os.environ['PATH']}", "HOME": str(self.home),
            "NO_COLOR": "1", "PYTHONDONTWRITEBYTECODE": "1", "OS_NAME": "Linux",
        }
        self.stub("uname", 'case "$1" in -s) echo "$OS_NAME" ;; -m) echo arm64 ;; esac')
        self.stub("node", "echo v22.19.0")
        self.stub("pi", 'printf "%s\\n" "$PWD" "$@" > "$HOME/args"')
        self.stub("tmux", '''case "$1" in
          has-session|list-sessions) exit 1 ;;
          display-message) echo other ;;
          *) printf '%s\\n' "$@" >> "$HOME/tmux-args" ;;
        esac''')
        for name in ("sudo", "pkg", "apt", "brew", "sshd", "pkill", "proot-distro", "termux-wake-lock", "termux-wake-unlock", "npm", "curl"):
            self.stub(name, 'echo "$0" >> "$HOME/unexpected"; exit 99')

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def call(self, *args, script=None, expected=0):
        result = subprocess.run([str(script or self.cli), *args], env=self.env, cwd=self.home,
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        self.assertFalse((self.home / "unexpected").exists())
        return result.stdout + result.stderr

    def test_native_install_lifecycle_and_platform_guards(self):
        for name, label in (("Linux", "linux"), ("Darwin", "macos")):
            with self.subTest(host=name):
                self.env["OS_NAME"] = name
                self.call("--skip-agents", script=ROOT / "setup.sh")
                self.cli = self.home / ".local/bin/oo"
                self.assertIn(label, self.call("status", "--fast"))
                self.assertIn("not managed", self.call("doctor", "--check-only"))
                self.call("start")
                self.call("stop")
                for cmd in ("font", "keys", "debian"):
                    self.assertIn("Termux", self.call(cmd, expected=2))
                self.call("update", "--force-keys", expected=2)
                self.assertFalse((self.home / ".ssh").exists())
                self.assertFalse((self.home / ".termux").exists())

    def test_termux_fast_setup_preserves_services_and_guest_boundary(self):
        prefix = self.home / "termux"
        self.env.update(TERMUX_VERSION="test", PREFIX=str(prefix))
        (prefix / "var/lib/proot-distro/containers/debian/rootfs").mkdir(parents=True)
        for name in ("gh", "jq", "sshd", "xz", "openssl", "termux-battery-status"):
            self.stub(name, "exit 0")
        self.stub("proot-distro", 'printf "%s\\n" "$@" > "$HOME/guest"')
        self.call("--skip-upgrade", "--skip-pkg", "--skip-ssh", "--fast-debian",
                  "--skip-font", "--skip-keys", "--skip-agents", script=ROOT / "setup.sh")
        args = (self.home / "guest").read_text().splitlines()
        self.assertIn("/mnt/oo/scripts/debian-setup.sh", args)
        self.assertIn(f"{self.home}/projects:/root/projects", args)
        self.cli = prefix / "bin/oo"
        self.assertIn("Termux:", self.call("help"))
        self.call("debian", "--", "node", "-v")
        self.assertEqual((self.home / "guest").read_text().splitlines()[-3:], ["--", "node", "-v"])
        self.assertIn("refusing to manage SSH", self.call("stop", expected=1))

    def test_bootstrap_and_private_pi_install(self):
        self.env["OO_DIR"] = str(ROOT)
        self.stub("git", '''case "$*" in
          *"remote get-url origin") echo https://github.com/harryngai/oo-o00o-dev.git ;;
          *status*) echo " M VERSION" ;;
          --version) echo git ;;
          *) exit 99 ;;
        esac''')
        self.stub("npm", 'printf "%s\\n" "$@" > "$HOME/npm-args"')
        self.call("--skip-agents", "--update-pi", script=ROOT / "scripts/install.sh")
        self.assertIn(str(self.home / ".local/share/oo/runtime"), (self.home / "npm-args").read_text().splitlines())
        link = self.home / ".local/bin/oo"
        link.unlink()
        link.write_text("unrelated")
        self.call("--skip-agents", script=ROOT / "setup.sh", expected=1)
        self.assertEqual(link.read_text(), "unrelated")
        self.env["OS_NAME"] = "unsupported"
        self.call(script=ROOT / "scripts/install.sh", expected=1)

    def test_native_job_uses_selected_directory_and_literal_prompt(self):
        project = self.home / "projects/my project"
        project.mkdir(parents=True)
        prompt = 'Literal $(test) "quotes"'
        out = self.call("jobs", "add", "* * * * *", prompt, "--dir", str(project), "--no-start")
        jid = out.split()[2]
        state = self.home / ".local/state/oo/jobs.json"
        data = json.loads(state.read_text())
        job = data["jobs"][0]
        self.assertEqual(job["last_run_minute"], "".join(c for c in job["created_at"] if c.isdigit()))
        self.assertIn(jid, self.call("jobs", "list"))
        self.call("jobs", "run", jid)
        self.assertEqual((self.home / "args").read_text().splitlines(), [str(project), "--print", "--", prompt])
        job.update(running=True, running_pid=os.getpid())
        state.write_text(json.dumps(data))
        self.assertIn("already running", self.call("jobs", "run", jid, expected=1))
        self.call("start")
        self.assertIn("runner", (self.home / "tmux-args").read_text().splitlines())

    def test_nested_tmux_switches_instead_of_attaching(self):
        self.env["TMUX"] = "existing"
        self.call("pi")
        args = (self.home / "tmux-args").read_text().splitlines()
        self.assertIn("switch-client", args)
        self.assertNotIn("attach-session", args)
        self.assertIn(str(ROOT / "scripts/runtime.sh"), args)

    def test_agents_keep_private_and_user_modified_files(self):
        self.env["OS_NAME"] = "Darwin"
        src = self.home / ".local/share/oo/sources/hihi-sh/agents"
        (src / "skills/example").mkdir(parents=True)
        (src / "AGENTS.md").write_text("shared")
        (src / "skills/example/SKILL.md").write_text("one")
        dest = self.home / ".pi/agent"
        dest.mkdir(parents=True)
        (dest / "AGENTS.local.md").write_text("mine")
        (dest / "auth.json").write_text("untouched")
        self.call("agents", "--skip-pull")
        self.assertEqual((dest / "AGENTS.md").read_text(), "shared\n\nmine")
        self.assertIn("macOS", (dest / "ENVIRONMENT.md").read_text())
        (dest / "skills/example/SKILL.md").write_text("custom")
        (src / "skills/example/SKILL.md").write_text("two")
        (src / "AGENTS.md").write_text("updated")
        self.assertIn("Keeping local file", self.call("agents", "--skip-pull"))
        self.assertEqual((dest / "AGENTS.md").read_text(), "updated\n\nmine")
        self.assertEqual((dest / "skills/example/SKILL.md").read_text(), "custom")
        self.assertEqual((dest / "auth.json").read_text(), "untouched")


if __name__ == "__main__":
    unittest.main()
