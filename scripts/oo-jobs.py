#!/usr/bin/env python3
"""Lightweight scheduler for recurring (5-field cron) and one-off `pi --print` jobs.

Runs on Android Termux inside a single detached tmux session (`oo-jobs`),
invoking `proot-distro login debian` only when a job is actually due.
Uses only the Python standard library.
"""

from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import json
import os
import posixpath
import re
import secrets
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

DEFAULT_TIMEOUT = "30m"
MAX_PROMPT_BYTES = 256 * 1024
SESSION_NAME = "oo-jobs"

STATE_DIR = Path(os.environ.get("OO_STATE_DIR", str(Path.home() / ".local/state/oo")))
STORE_FILE = STATE_DIR / "jobs.json"
LOCK_FILE = STATE_DIR / "jobs.lock"
LOGS_DIR = STATE_DIR / "logs"
PROJECTS_DIR = Path.home() / "projects"

DURATION_RE = re.compile(r"^(\d+)([smhd])$")
AT_RE = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$")

CRON_HELP = """\
Cron format (5 fields, local time):
  ┌──────── minute (0-59)
  │ ┌────── hour (0-23)
  │ │ ┌──── day of month (1-31)
  │ │ │ ┌── month (1-12)
  │ │ │ │ ┌ day of week (0-7, 0 or 7 = Sun)
  * * * * *

Examples:
  oo jobs add "0 3 * * *" ./prompt.md                       # Daily at 03:00
  oo jobs add "0 9 * * 1-5" "Summarize repo status"         # Weekdays at 09:00
  oo jobs add "*/30 * * * *" ./check.md --dir ~/projects/a  # Every 30 minutes
  oo jobs add --in 30m "Run test summary"                   # Once in 30 minutes
  oo jobs add --at 23:30 ./nightly.md                       # Once at 23:30 (or tomorrow)
  oo jobs add --once "30 9 25 12 *" "Holiday check"         # Once via cron

Note: Unattended `pi --print` runs with tool access inside the job's working directory.
Keep scheduled prompts scoped appropriately and prefer plugged-in power + wake lock
for overnight schedules.
"""


def use_color() -> bool:
    if os.environ.get("FORCE_COLOR") == "1":
        return True
    return sys.stdout.isatty() and not os.environ.get("NO_COLOR") and os.environ.get("TERM") != "dumb"


def c(text: str, code: str) -> str:
    if not use_color():
        return text
    return f"\033[{code}m{text}\033[0m"


def ensure_state_dirs() -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    LOGS_DIR.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(LOGS_DIR, 0o700)
    except OSError:
        pass


def parse_duration(raw: str, *, min_secs: int = 1, max_secs: int = 365 * 86400) -> int:
    s = raw.strip().lower()
    m = DURATION_RE.match(s)
    if not m:
        raise ValueError(f"invalid duration {raw!r} (expected e.g. 30m, 2h, 90s, 1d)")
    val = int(m.group(1))
    unit = m.group(2)
    mult = {"s": 1, "m": 60, "h": 3600, "d": 86400}[unit]
    secs = val * mult
    if secs < min_secs or secs > max_secs:
        raise ValueError(f"duration {raw!r} out of allowed range ({min_secs}s..{max_secs}s)")
    return secs


def _parse_cron_field(token: str, lo: int, hi: int, *, is_dow: bool = False) -> tuple[set[int], bool]:
    token = token.strip()
    if not token:
        raise ValueError("empty cron field")
    is_wild = token == "*"
    out: set[int] = set()

    for part in token.split(","):
        part = part.strip()
        if not part:
            raise ValueError(f"empty item in cron field {token!r}")
        if "/" in part:
            base, step_str = part.split("/", 1)
            if not step_str.isdigit():
                raise ValueError(f"invalid step {step_str!r} in {part!r}")
            step = int(step_str)
            if step <= 0:
                raise ValueError(f"step must be > 0 in {part!r}")
        else:
            base = part
            step = 1

        if base == "*":
            start, end = lo, hi
        elif "-" in base:
            a_str, b_str = base.split("-", 1)
            if not (a_str.isdigit() and b_str.isdigit()):
                raise ValueError(f"invalid range {base!r}")
            start, end = int(a_str), int(b_str)
            if start < lo or end > hi or start > end:
                raise ValueError(f"range {base!r} out of bounds ({lo}-{hi})")
        else:
            if not base.isdigit():
                raise ValueError(f"invalid value {base!r}")
            start = int(base)
            if start < lo or start > hi:
                raise ValueError(f"value {start} out of bounds ({lo}-{hi})")
            end = hi if "/" in part else start

        for v in range(start, end + 1, step):
            out.add(0 if (is_dow and v == 7) else v)

    if not out:
        raise ValueError(f"cron field {token!r} matched no values")
    return out, is_wild


def parse_cron(expr: str) -> dict[str, Any]:
    fields = expr.strip().split()
    if len(fields) != 5:
        raise ValueError(f"cron expression must have 5 fields (got {len(fields)}): {expr!r}")
    mins, _ = _parse_cron_field(fields[0], 0, 59)
    hours, _ = _parse_cron_field(fields[1], 0, 23)
    doms, dom_wild = _parse_cron_field(fields[2], 1, 31)
    months, _ = _parse_cron_field(fields[3], 1, 12)
    dows, dow_wild = _parse_cron_field(fields[4], 0, 7, is_dow=True)
    return {
        "expr": " ".join(fields),
        "mins": mins,
        "hours": hours,
        "doms": doms,
        "dom_wild": dom_wild,
        "months": months,
        "dows": dows,
        "dow_wild": dow_wild,
    }


def _cron_day_matches(parsed: dict[str, Any], cur: dt.datetime) -> bool:
    cron_dow = (cur.weekday() + 1) % 7
    dom_ok = cur.day in parsed["doms"]
    dow_ok = cron_dow in parsed["dows"]
    if not parsed["dom_wild"] and not parsed["dow_wild"]:
        return dom_ok or dow_ok
    return dom_ok and dow_ok


def cron_matches(parsed: dict[str, Any], cur: dt.datetime) -> bool:
    return (
        cur.month in parsed["months"]
        and _cron_day_matches(parsed, cur)
        and cur.hour in parsed["hours"]
        and cur.minute in parsed["mins"]
    )


def next_cron_time(parsed: dict[str, Any], after: dt.datetime | None = None) -> dt.datetime | None:
    if after is None:
        after = dt.datetime.now()
    cur = after.replace(second=0, microsecond=0) + dt.timedelta(minutes=1)
    limit = cur + dt.timedelta(days=366 * 5)

    while cur <= limit:
        if cur.month not in parsed["months"]:
            year = cur.year + (1 if cur.month == 12 else 0)
            month = 1 if cur.month == 12 else cur.month + 1
            cur = cur.replace(year=year, month=month, day=1, hour=0, minute=0)
            continue
        if not _cron_day_matches(parsed, cur):
            cur = (cur + dt.timedelta(days=1)).replace(hour=0, minute=0)
            continue
        if cur.hour not in parsed["hours"]:
            cur = (cur + dt.timedelta(hours=1)).replace(minute=0)
            continue
        if cur.minute not in parsed["mins"]:
            cur = cur + dt.timedelta(minutes=1)
            continue
        return cur
    return None


def compute_next_run(job: dict[str, Any], now: dt.datetime | None = None) -> dt.datetime | None:
    if not job.get("enabled", True):
        return None
    if now is None:
        now = dt.datetime.now()
    if job.get("kind") == "once_at":
        ts = job.get("run_at")
        if ts is None:
            return None
        return dt.datetime.fromtimestamp(float(ts))
    if job.get("kind") == "cron":
        parsed = parse_cron(job["cron"])
        return next_cron_time(parsed, now)
    return None


class LockedStore:
    def __init__(self) -> None:
        ensure_state_dirs()
        self._lock_fh = None

    def __enter__(self) -> "LockedStore":
        self._lock_fh = open(LOCK_FILE, "a+", encoding="utf-8")
        try:
            os.chmod(LOCK_FILE, 0o600)
        except OSError:
            pass
        fcntl.flock(self._lock_fh.fileno(), fcntl.LOCK_EX)
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        if self._lock_fh is not None:
            fcntl.flock(self._lock_fh.fileno(), fcntl.LOCK_UN)
            self._lock_fh.close()
            self._lock_fh = None

    def load(self) -> dict[str, Any]:
        if not STORE_FILE.exists():
            return {"version": 1, "jobs": []}
        try:
            data = json.loads(STORE_FILE.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise RuntimeError(f"failed to read {STORE_FILE}: {exc}") from exc
        if not isinstance(data, dict) or not isinstance(data.get("jobs"), list):
            raise RuntimeError(f"invalid jobs store format in {STORE_FILE}")
        return data

    def save(self, data: dict[str, Any]) -> None:
        ensure_state_dirs()
        fd, tmp_path = tempfile.mkstemp(prefix=".jobs.", suffix=".tmp", dir=str(STATE_DIR))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                json.dump(data, fh, indent=2)
                fh.write("\n")
            os.chmod(tmp_path, 0o600)
            os.replace(tmp_path, STORE_FILE)
        except Exception:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
            raise


def resolve_work_dir(raw_dir: str | None) -> str:
    projects_real = os.path.realpath(str(PROJECTS_DIR))
    if raw_dir is None:
        cwd_real = os.path.realpath(os.getcwd())
        if cwd_real == projects_real or cwd_real.startswith(projects_real + os.sep):
            rel = os.path.relpath(cwd_real, projects_real)
            return "/root/projects" if rel == "." else posixpath.join("/root/projects", rel.replace(os.sep, "/"))
        return "/root/projects"

    expanded = os.path.expanduser(raw_dir.strip())
    if expanded.startswith("/root/projects"):
        norm = posixpath.normpath(expanded)
        if norm != "/root/projects" and not norm.startswith("/root/projects/"):
            raise ValueError(f"--dir must stay inside /root/projects: {raw_dir}")
        return norm

    real = os.path.realpath(expanded)
    if real == projects_real or real.startswith(projects_real + os.sep):
        rel = os.path.relpath(real, projects_real)
        return "/root/projects" if rel == "." else posixpath.join("/root/projects", rel.replace(os.sep, "/"))

    raise ValueError(f"--dir must be under {PROJECTS_DIR} or /root/projects (got {raw_dir})")


def resolve_prompt(raw_prompt: str) -> dict[str, str]:
    expanded = os.path.expanduser(raw_prompt)
    looks_like_path = raw_prompt.startswith(("./", "../", "/", "~/"))
    if os.path.isfile(expanded):
        abs_path = os.path.realpath(expanded)
        data = Path(abs_path).read_bytes()
        if not data.strip():
            raise ValueError(f"prompt file is empty: {abs_path}")
        if len(data) > MAX_PROMPT_BYTES:
            raise ValueError(f"prompt file exceeds {MAX_PROMPT_BYTES} bytes: {abs_path}")
        data.decode("utf-8")
        return {"prompt_type": "file", "prompt_file": abs_path}

    if looks_like_path:
        raise ValueError(f"prompt file not found: {raw_prompt}")

    if not raw_prompt.strip():
        raise ValueError("prompt cannot be empty")
    if len(raw_prompt.encode("utf-8")) > MAX_PROMPT_BYTES:
        raise ValueError(f"prompt exceeds {MAX_PROMPT_BYTES} bytes")
    return {"prompt_type": "text", "prompt_text": raw_prompt}


def read_job_prompt_text(job: dict[str, Any]) -> str:
    if job.get("prompt_type") == "file":
        p = Path(job["prompt_file"])
        if not p.is_file():
            raise RuntimeError(f"prompt file missing: {p}")
        raw = p.read_bytes()
        if len(raw) > MAX_PROMPT_BYTES:
            raise RuntimeError(f"prompt file exceeds {MAX_PROMPT_BYTES} bytes: {p}")
        text = raw.decode("utf-8")
        if not text.strip():
            raise RuntimeError(f"prompt file is empty: {p}")
        return text
    text = str(job.get("prompt_text", ""))
    if not text.strip():
        raise RuntimeError("stored prompt is empty")
    return text


def tmux_available() -> bool:
    return shutil.which("tmux") is not None


def runner_is_running() -> bool:
    if not tmux_available():
        return False
    res = subprocess.run(
        ["tmux", "has-session", "-t", SESSION_NAME],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    return res.returncode == 0


def start_runner() -> bool:
    if runner_is_running():
        return True
    if not tmux_available():
        print(c("Warning:", "33") + " tmux not found; cannot start background scheduler.", file=sys.stderr)
        return False
    if shutil.which("termux-wake-lock"):
        subprocess.run(["termux-wake-lock"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    script_path = os.path.realpath(__file__)
    cmd = shlex.join([sys.executable, script_path, "runner"])
    res = subprocess.run(
        ["tmux", "new-session", "-d", "-s", SESSION_NAME, "-n", "jobs", cmd],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        print(c("Error:", "31") + f" failed to start tmux session {SESSION_NAME}: {res.stderr.strip()}", file=sys.stderr)
        return False
    return True


def stop_runner() -> bool:
    if not runner_is_running():
        return False
    subprocess.run(
        ["tmux", "kill-session", "-t", SESSION_NAME],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    return True


def format_schedule(job: dict[str, Any]) -> str:
    if job.get("kind") == "once_at":
        when = dt.datetime.fromtimestamp(float(job["run_at"])).strftime("%m.%d %H:%M")
        return f"once@{when}"
    suffix = " (once)" if job.get("once") else ""
    return f"{job['cron']}{suffix}"


def prompt_preview(job: dict[str, Any]) -> str:
    if job.get("name"):
        return str(job["name"])
    if job.get("prompt_type") == "file":
        return os.path.basename(job["prompt_file"])
    txt = " ".join(str(job.get("prompt_text", "")).split())
    return txt[:34] + "..." if len(txt) > 37 else txt


def find_job(data: dict[str, Any], job_id: str) -> dict[str, Any] | None:
    for job in data["jobs"]:
        if job.get("id") == job_id:
            return job
    return None


def make_job_id(data: dict[str, Any]) -> str:
    existing = {j.get("id") for j in data["jobs"]}
    for _ in range(50):
        jid = secrets.token_hex(3)
        if jid not in existing:
            return jid
    raise RuntimeError("could not generate unique job id")


def execute_job(job_id: str) -> int:
    ensure_state_dirs()
    with LockedStore() as store:
        data = store.load()
        job = find_job(data, job_id)
        if job is None:
            print(c("Error:", "31") + f" job {job_id!r} not found. Check IDs with: oo jobs list", file=sys.stderr)
            return 1
        ts_now = dt.datetime.now()
        started_at = ts_now.strftime("%Y.%m.%d %H:%M:%S")
        ts_str = ts_now.strftime("%Y%m%d-%H%M%S")
        log_path = LOGS_DIR / f"{job_id}-{ts_str}.log"
        job["last_log"] = str(log_path)
        job["running"] = True
        job["last_run_start"] = started_at
        job_snapshot = dict(job)
        store.save(data)

    timeout_secs = int(job_snapshot.get("timeout_secs", 1800))
    rc = 1
    note = ""
    start_ts = time.monotonic()
    PROJECTS_DIR.mkdir(parents=True, exist_ok=True)

    fd = os.open(str(log_path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as log_fh:
            log_fh.write(f"=== job {job_id} ({prompt_preview(job_snapshot)}) ===\n")
            log_fh.write(f"started: {job_snapshot.get('last_run_start', '')}\n")
            log_fh.write(f"schedule: {format_schedule(job_snapshot)}\n")
            log_fh.write(f"work_dir: {job_snapshot['work_dir']}\n")
            log_fh.write(f"timeout: {timeout_secs}s\n\n")
            log_fh.flush()

            try:
                prompt_text = read_job_prompt_text(job_snapshot)
            except Exception as exc:
                log_fh.write(f"ERROR: {exc}\n")
                note = "prompt error"
                rc = 1
            else:
                inner_cmd = [
                    "env",
                    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                    "pi",
                    "--print",
                ]
                if job_snapshot.get("model"):
                    inner_cmd.extend(["--model", str(job_snapshot["model"])])
                inner_cmd.extend(["--", prompt_text])

                cmd = [
                    "proot-distro",
                    "login",
                    "debian",
                    "--shared-tmp",
                    "--bind",
                    f"{PROJECTS_DIR}:/root/projects",
                    "--work-dir",
                    job_snapshot["work_dir"],
                    "--",
                    *inner_cmd,
                ]

                proc = subprocess.Popen(
                    cmd,
                    stdin=subprocess.DEVNULL,
                    stdout=log_fh,
                    stderr=subprocess.STDOUT,
                    start_new_session=True,
                )
                try:
                    rc = proc.wait(timeout=timeout_secs)
                except subprocess.TimeoutExpired:
                    note = f"timeout after {timeout_secs}s"
                    log_fh.write(f"\nERROR: {note}\n")
                    try:
                        os.killpg(proc.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        try:
                            os.killpg(proc.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                        proc.wait(timeout=5)
                    rc = 124
                except FileNotFoundError as exc:
                    note = f"missing command: {exc}"
                    log_fh.write(f"\nERROR: {note}\n")
                    rc = 127

            elapsed = time.monotonic() - start_ts
            finished_at = dt.datetime.now().strftime("%Y.%m.%d %H:%M:%S")
            log_fh.write(f"\n=== finished: {finished_at} | exit={rc} | elapsed={elapsed:.1f}s")
            if note:
                log_fh.write(f" | {note}")
            log_fh.write(" ===\n")
    finally:
        finished_str = dt.datetime.now().strftime("%Y.%m.%d %H:%M")
        with LockedStore() as store:
            data = store.load()
            job = find_job(data, job_id)
            if job is not None:
                job["running"] = False
                job["last_run_at"] = finished_str
                job["last_exit"] = rc
                job["last_note"] = note
                store.save(data)

    return rc


def cmd_add(args: argparse.Namespace) -> int:
    pos = list(args.args)
    mode_count = sum(bool(x) for x in (args.in_dur, args.at_time, args.once))

    if args.in_dur and args.at_time:
        print(c("Error:", "31") + " cannot combine --in and --at.", file=sys.stderr)
        return 2

    now = dt.datetime.now()
    kind = ""
    cron_expr = ""
    run_at: float | None = None
    once = False

    if args.in_dur:
        if len(pos) != 1:
            print(c("Error:", "31") + " with --in, pass exactly one <prompt|file>.", file=sys.stderr)
            return 2
        secs = parse_duration(args.in_dur, min_secs=10)
        kind = "once_at"
        run_at = time.time() + secs
        once = True
        raw_prompt = pos[0]
    elif args.at_time:
        if len(pos) != 1:
            print(c("Error:", "31") + " with --at, pass exactly one <prompt|file>.", file=sys.stderr)
            return 2
        m = AT_RE.match(args.at_time.strip())
        if not m:
            raise ValueError(f"invalid --at time {args.at_time!r} (expected HH:MM, 24-hour)")
        target = now.replace(hour=int(m.group(1)), minute=int(m.group(2)), second=0, microsecond=0)
        if target <= now:
            target += dt.timedelta(days=1)
        kind = "once_at"
        run_at = target.timestamp()
        once = True
        raw_prompt = pos[0]
    else:
        if len(pos) != 2:
            print(c("Error:", "31") + " pass <cron> <prompt|file>, or use --in/--at <prompt|file>.", file=sys.stderr)
            return 2
        parsed = parse_cron(pos[0])
        if next_cron_time(parsed, now) is None:
            raise ValueError(f"cron expression {pos[0]!r} has no valid future run time")
        kind = "cron"
        cron_expr = parsed["expr"]
        once = bool(args.once)
        raw_prompt = pos[1]

    if mode_count > 1 and args.once and (args.in_dur or args.at_time):
        # --once is redundant with --in/--at; harmless.
        pass

    if args.model and (args.model.startswith("-") or "\n" in args.model or "\r" in args.model):
        raise ValueError(f"invalid --model value: {args.model!r}")

    timeout_secs = parse_duration(args.timeout, min_secs=10, max_secs=24 * 3600)
    work_dir = resolve_work_dir(args.dir)
    prompt_info = resolve_prompt(raw_prompt)

    with LockedStore() as store:
        data = store.load()
        jid = make_job_id(data)
        job: dict[str, Any] = {
            "id": jid,
            "enabled": True,
            "running": False,
            "kind": kind,
            "once": once,
            "work_dir": work_dir,
            "timeout_secs": timeout_secs,
            "created_at": now.strftime("%Y.%m.%d %H:%M"),
            **prompt_info,
        }
        if kind == "cron":
            job["cron"] = cron_expr
        else:
            job["run_at"] = run_at
        if args.name:
            job["name"] = args.name.strip()
        if args.model:
            job["model"] = args.model.strip()

        data["jobs"].append(job)
        store.save(data)

    nxt = compute_next_run(job, now)
    nxt_str = nxt.strftime("%Y.%m.%d %H:%M") if nxt else "n/a"
    print(f"{c('Added job', '32')} {c(jid, '1;36')} ({format_schedule(job)})")
    print(f"  Next run: {nxt_str}")
    print(f"  Work dir: {work_dir}")
    print(f"  Prompt:   {prompt_preview(job)}")

    if not args.no_start and shutil.which("tmux"):
        if start_runner():
            print(f"  Runner:   {c('running', '32')} (tmux session {SESSION_NAME})")
    return 0


def cmd_list(_args: argparse.Namespace) -> int:
    with LockedStore() as store:
        data = store.load()
    jobs = data["jobs"]
    running = runner_is_running()
    r_text = c("running", "32") if running else c("stopped", "33")
    print(f"{c('oo jobs', '1;36')}  runner: {r_text} ({len(jobs)} total)\n")

    if not jobs:
        print("  No jobs scheduled. Run: oo jobs --help")
        return 0

    now = dt.datetime.now()
    for job in jobs:
        jid = job["id"]
        if job.get("running"):
            st_raw = "running"
            st = c(st_raw, "36")
        elif job.get("enabled", True):
            st_raw = "enabled"
            st = c(st_raw, "32")
        else:
            st_raw = "disabled"
            st = c(st_raw, "2")
        st_padded = st + (" " * max(0, 9 - len(st_raw)))
        nxt = compute_next_run(job, now)
        nxt_str = nxt.strftime("%m.%d %H:%M") if nxt else "-"
        last_rc = job.get("last_exit")
        if last_rc is None:
            last_str = "never"
        elif last_rc == 0:
            last_str = c(f"ok ({job.get('last_run_at', '')})", "32")
        else:
            last_str = c(f"exit {last_rc} ({job.get('last_run_at', '')})", "31")
        print(f"  {c(jid, '1;36')}  {st_padded}  {format_schedule(job):<18}  next: {nxt_str:<11}  last: {last_str}")
        print(f"          {prompt_preview(job)}  {c(job['work_dir'], '2')}")
    return 0


def cmd_toggle(job_id: str, enabled: bool) -> int:
    with LockedStore() as store:
        data = store.load()
        job = find_job(data, job_id)
        if job is None:
            print(c("Error:", "31") + f" job {job_id!r} not found. Check IDs with: oo jobs list", file=sys.stderr)
            return 1
        job["enabled"] = enabled
        store.save(data)
    state = c("enabled", "32") if enabled else c("disabled", "33")
    print(f"Job {job_id}: {state}")
    return 0


def cmd_rm(job_id: str) -> int:
    with LockedStore() as store:
        data = store.load()
        before = len(data["jobs"])
        data["jobs"] = [j for j in data["jobs"] if j.get("id") != job_id]
        if len(data["jobs"]) == before:
            print(c("Error:", "31") + f" job {job_id!r} not found. Check IDs with: oo jobs list", file=sys.stderr)
            return 1
        store.save(data)
    print(f"Removed job {job_id}.")
    return 0


def format_log_line(line: str, in_header: bool) -> tuple[str, bool]:
    if not use_color():
        if in_header and line == "":
            return line, False
        return line, in_header
    if line.startswith("=== job ") and line.endswith(" ==="):
        return c(line, "1;36"), True
    if line.startswith("=== finished: ") and line.endswith(" ==="):
        if "| exit=0 |" in line:
            return c(line, "1;32"), False
        return c(line, "1;31"), False
    if in_header:
        if line == "":
            return line, False
        for key in ("started:", "schedule:", "work_dir:", "timeout:"):
            if line.startswith(key):
                val = line[len(key):]
                return c(key, "34") + val, True
    if line.startswith("ERROR:"):
        return c(line, "1;31"), in_header
    return line, in_header


def cmd_logs(args: argparse.Namespace) -> int:
    with LockedStore() as store:
        data = store.load()
        job = find_job(data, args.id)
        if job is None:
            print(c("Error:", "31") + f" job {args.id!r} not found. Check IDs with: oo jobs list", file=sys.stderr)
            return 1
        log_path_str = job.get("last_log")
    if not log_path_str:
        print(f"No logs yet for job {args.id}.")
        return 0
    log_path = Path(log_path_str)
    if not log_path.exists():
        print(f"Log file not found: {log_path}")
        return 1
    content = log_path.read_text(encoding="utf-8", errors="replace")
    all_lines = content.splitlines()
    # Compute header state across all lines so `-n` slicing stays accurate.
    rendered: list[str] = []
    in_header = False
    for line in all_lines:
        styled, in_header = format_log_line(line, in_header)
        rendered.append(styled)
    if args.lines and args.lines > 0:
        rendered = rendered[-args.lines:]
    if rendered:
        print("\n".join(rendered))
    return 0


def cmd_run(job_id: str) -> int:
    rc = execute_job(job_id)
    if rc == 0:
        print(c(f"Job {job_id} finished (exit 0).", "32"))
    else:
        print(c(f"Job {job_id} finished with exit {rc}.", "31"), file=sys.stderr)
    return rc


def cmd_summary(_args: argparse.Namespace) -> int:
    if not STORE_FILE.exists():
        print(f"RUNNER={'running' if runner_is_running() else 'stopped'}")
        print("TOTAL=0")
        print("ENABLED=0")
        print("NEXT=none")
        print("LAST=none")
        return 0
    with LockedStore() as store:
        data = store.load()
    jobs = data["jobs"]
    enabled = [j for j in jobs if j.get("enabled", True)]
    now = dt.datetime.now()
    next_pair: tuple[dt.datetime, dict[str, Any]] | None = None
    last_pair: tuple[str, dict[str, Any]] | None = None

    for j in enabled:
        nxt = compute_next_run(j, now)
        if nxt is not None and (next_pair is None or nxt < next_pair[0]):
            next_pair = (nxt, j)
    for j in jobs:
        if j.get("last_run_at"):
            val = str(j["last_run_at"])
            if last_pair is None or val > last_pair[0]:
                last_pair = (val, j)

    print(f"RUNNER={'running' if runner_is_running() else 'stopped'}")
    print(f"TOTAL={len(jobs)}")
    print(f"ENABLED={len(enabled)}")
    if next_pair:
        print(f"NEXT={next_pair[0].strftime('%m.%d %H:%M')} ({next_pair[1]['id']} {prompt_preview(next_pair[1])})")
    else:
        print("NEXT=none")
    if last_pair:
        rc = last_pair[1].get("last_exit")
        status = f"exit {rc}" if rc is not None else "running"
        print(f"LAST={last_pair[0]} ({last_pair[1]['id']} {status})")
    else:
        print("LAST=none")
    return 0


def cmd_runner(_args: argparse.Namespace) -> int:
    stop_event = threading.Event()
    active_threads: dict[str, threading.Thread] = {}

    def handle_sig(_signum, _frame) -> None:
        stop_event.set()

    signal.signal(signal.SIGTERM, handle_sig)
    signal.signal(signal.SIGINT, handle_sig)

    def spawn_job(job_id: str) -> None:
        def target() -> None:
            try:
                execute_job(job_id)
            finally:
                active_threads.pop(job_id, None)

        t = threading.Thread(target=target, name=f"job-{job_id}", daemon=False)
        active_threads[job_id] = t
        t.start()

    # Clear stale running flags left behind if a previous runner died unexpectedly.
    with LockedStore() as store:
        data = store.load()
        reset = False
        for job in data["jobs"]:
            if job.get("running"):
                job["running"] = False
                reset = True
        if reset:
            store.save(data)

    while not stop_event.is_set():
        now = dt.datetime.now()
        now_ts = now.timestamp()
        cur_min = now.strftime("%Y%m%d%H%M")
        due_ids: list[str] = []
        next_wake_ts = (now.replace(second=0, microsecond=0) + dt.timedelta(minutes=1)).timestamp()

        with LockedStore() as store:
            data = store.load()
            changed = False
            for job in data["jobs"]:
                if not job.get("enabled", True):
                    continue
                jid = job["id"]
                if jid in active_threads or job.get("running"):
                    continue

                if job.get("kind") == "once_at":
                    run_at = float(job.get("run_at", 0))
                    if now_ts >= run_at:
                        job["enabled"] = False
                        changed = True
                        due_ids.append(jid)
                    elif run_at < next_wake_ts:
                        next_wake_ts = run_at
                elif job.get("kind") == "cron":
                    if job.get("last_run_minute") == cur_min:
                        continue
                    try:
                        parsed = parse_cron(job["cron"])
                    except ValueError:
                        job["enabled"] = False
                        job["last_note"] = "invalid cron"
                        changed = True
                        continue
                    if cron_matches(parsed, now):
                        job["last_run_minute"] = cur_min
                        if job.get("once"):
                            job["enabled"] = False
                        changed = True
                        due_ids.append(jid)
            if changed:
                store.save(data)

        for jid in due_ids:
            spawn_job(jid)

        sleep_secs = max(0.5, min(10.0, next_wake_ts - time.time() + 0.1))
        stop_event.wait(sleep_secs)

    for t in list(active_threads.values()):
        t.join(timeout=10)
    return 0


PUBLIC_COMMANDS = ("add", "list", "run", "logs", "enable", "disable", "rm", "start", "stop")


class FriendlyParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        msg = message
        if "invalid choice:" in msg:
            m = re.search(r"invalid choice: '([^']+)'", msg)
            bad = m.group(1) if m else "?"
            msg = f"unknown command '{bad}' (valid: {', '.join(PUBLIC_COMMANDS)})"
        elif "following arguments are required: id" in msg:
            msg = "missing job id (check IDs with: oo jobs list)"
        elif "following arguments are required: args" in msg:
            msg = 'missing schedule/prompt (e.g. oo jobs add "0 3 * * *" ./prompt.md)'
        print(f"{c('Error:', '31')} {msg}", file=sys.stderr)
        print(f"Try: {c('oo jobs --help', '36')}", file=sys.stderr)
        raise SystemExit(2)


def build_parser() -> FriendlyParser:
    parser = FriendlyParser(
        prog="oo jobs",
        description="Schedule recurring (5-field cron) and one-off `pi --print` jobs.",
        epilog=CRON_HELP,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    sub = parser.add_subparsers(
        dest="subcmd",
        metavar="{add,list,run,logs,enable,disable,rm,start,stop}",
        parser_class=FriendlyParser,
    )

    p_add = sub.add_parser("add", help="Add a recurring cron or one-off job")
    p_add.add_argument("args", nargs="+", help="<cron> <prompt|file>, or <prompt|file> with --in/--at")
    p_add.add_argument("--in", dest="in_dur", help="Run once after duration (e.g. 30m, 2h, 1d)")
    p_add.add_argument("--at", dest="at_time", help="Run once at HH:MM (24-hour; tomorrow if past)")
    p_add.add_argument("--once", action="store_true", help="Disable cron job after first run")
    p_add.add_argument("--dir", help="Working dir under ~/projects or /root/projects")
    p_add.add_argument("--name", help="Friendly job label")
    p_add.add_argument("--model", help="Optional pi --model pattern")
    p_add.add_argument("--timeout", default=DEFAULT_TIMEOUT, help=f"Job timeout (default: {DEFAULT_TIMEOUT})")
    p_add.add_argument("--no-start", action="store_true", help="Do not auto-start the runner session")

    sub.add_parser("list", help="List scheduled jobs")

    p_run = sub.add_parser("run", help="Run a job immediately in the foreground")
    p_run.add_argument("id")

    p_logs = sub.add_parser("logs", aliases=["log"], help="Show latest log for a job")
    p_logs.add_argument("id")
    p_logs.add_argument("-n", "--lines", type=int, default=0, help="Show only the last N lines")

    p_en = sub.add_parser("enable", help="Enable a job")
    p_en.add_argument("id")

    p_dis = sub.add_parser("disable", help="Disable a job")
    p_dis.add_argument("id")

    p_rm = sub.add_parser("rm", help="Remove a job")
    p_rm.add_argument("id")

    sub.add_parser("start", help="Start the background tmux scheduler (oo-jobs)")
    sub.add_parser("stop", help="Stop the background tmux scheduler (oo-jobs)")
    return parser


def main(argv: list[str] | None = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    # Keep internal subcommands out of argparse so --help and error messages stay clean.
    if raw_argv and raw_argv[0] == "runner":
        return cmd_runner(argparse.Namespace())
    if raw_argv and raw_argv[0] == "summary":
        return cmd_summary(argparse.Namespace())

    parser = build_parser()
    args = parser.parse_args(raw_argv)
    subcmd = args.subcmd or "list"

    try:
        if subcmd == "add":
            return cmd_add(args)
        if subcmd == "list":
            return cmd_list(args)
        if subcmd == "run":
            return cmd_run(args.id)
        if subcmd in ("logs", "log"):
            return cmd_logs(args)
        if subcmd == "enable":
            return cmd_toggle(args.id, True)
        if subcmd == "disable":
            return cmd_toggle(args.id, False)
        if subcmd == "rm":
            return cmd_rm(args.id)
        if subcmd == "start":
            if start_runner():
                print(c(f"Scheduler running (tmux session {SESSION_NAME}).", "32"))
                return 0
            return 1
        if subcmd == "stop":
            if stop_runner():
                print(c("Scheduler stopped.", "33"))
            else:
                print("Scheduler was not running.")
            return 0
        parser.print_help()
        return 2
    except ValueError as exc:
        print(c("Error:", "31") + f" {exc}", file=sys.stderr)
        print(f"Try: {c('oo jobs --help', '36')}", file=sys.stderr)
        return 2
    except RuntimeError as exc:
        print(c("Error:", "31") + f" {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
