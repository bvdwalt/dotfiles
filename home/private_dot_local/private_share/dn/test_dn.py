"""Behaviour tests for dn. They use a fake dotnet, so no real build runs."""
import os
import signal
import sqlite3
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

DN = str(Path.home() / ".local/bin/dn")
FAKE = """#!/bin/sh
for a in "$@"; do case "$a" in -flp9:LogFile=*) f=${a#-flp9:LogFile=}; f=${f%%;*};; esac; done
echo "fake $SDK $*"
[ -n "$FAKE_SLEEP" ] && { trap 'exit 0' INT TERM; sleep "$FAKE_SLEEP" & wait $!; }
[ -n "$f" ] && printf 'Target Performance Summary:\\n  2000 ms  VSTest  1 calls\\n  50 ms  CoreCompile  31 calls\\n\\nTask Performance Summary:\\n  9 ms  Csc  2 calls\\n' > "$f"
exit ${FAKE_EXIT:-0}
"""


class DnTest(unittest.TestCase):
    def setUp(self):
        self.dir = Path(os.path.realpath(tempfile.mkdtemp()))
        self.env = {**os.environ, "DN_HOME": str(self.dir / "state"), "HOME": str(self.dir)}
        self.env.pop("DN_ACTIVE", None)
        self.repo = self.dir / "repo"
        self.repo.mkdir()
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        self.sdk("99.0", "current")
        self.env["PATH"] = f"{self.dir / 'current'}:{self.env['PATH']}"
        self.processes = self.dir / "processes"
        self.processes.touch()
        (self.dir / "current/ps").write_text(f"#!/bin/sh\ncat {self.processes}\n")
        (self.dir / "current/ps").chmod(0o755)

    def sdk(self, version, folder):
        root = self.dir / folder
        (root / "sdk" / f"{version}.100").mkdir(parents=True)
        (root / "dotnet").write_text(FAKE.replace("$SDK", version))
        (root / "dotnet").chmod(0o755)

    def dn(self, *args, **env):
        return subprocess.run([DN, *args], cwd=self.repo, env={**self.env, **env}, capture_output=True, text=True)

    def rows(self):
        db = sqlite3.connect(self.dir / "state/runs.db")
        db.row_factory = sqlite3.Row
        return db.execute("select * from runs order by id").fetchall()

    def test_output_exit_code_and_metrics(self):
        r = self.dn("test", "X.csproj", "--filter", "A|B", FAKE_EXIT="3")
        self.assertEqual(3, r.returncode)
        self.assertIn("fake 99.0 test X.csproj --filter A|B", r.stdout)
        row = self.rows()[0]
        self.assertEqual((3, 0, 31, 2, 2.0),
                         tuple(row[c] for c in ("exit_code", "interrupted", "projects", "compiled", "test_seconds")))

    def test_logger_goes_before_double_dash(self):
        self.assertRegex(self.dn("test", "X", "--", "Foo=1").stdout, r"-flp9:\S+ -- Foo=1")

    def test_ctrl_c_is_not_a_success(self):
        for number in (signal.SIGINT, signal.SIGTERM):
            p = subprocess.Popen([DN, "build"], cwd=self.repo, env={**self.env, "FAKE_SLEEP": "20"}, start_new_session=True)
            time.sleep(1.5)
            os.killpg(p.pid, number) if number == signal.SIGINT else p.send_signal(number)
            self.assertEqual(128 + number, p.wait(timeout=5))
        self.dn("build")
        self.assertEqual([1, 1, 0], [r["interrupted"] for r in self.rows()])
        self.assertIn("RUNS", self.dn("impact", "1").stdout)
        self.assertNotIn(" 3 ", self.dn("impact", "1").stdout)

    def test_runs_never_overlap(self):
        log = self.dir / "log"
        script = f"echo s >> {log}; sleep 0.3; echo e >> {log}"
        ps = [subprocess.Popen([DN, "--", "sh", "-c", script], cwd=self.repo, env=self.env, stderr=subprocess.DEVNULL)
              for _ in range(6)]
        [p.wait() for p in ps]
        self.assertEqual("se" * 6, log.read_text().replace("\n", ""))
        self.assertEqual(6, len(self.rows()))

    def test_lock_is_free_after_kill_9(self):
        p = subprocess.Popen([DN, "--", "sleep", "3"], cwd=self.repo, env=self.env)
        time.sleep(1)
        p.kill()
        p.wait()
        self.assertEqual(0, subprocess.run([DN, "build"], cwd=self.repo, env=self.env, timeout=10,
                                           capture_output=True).returncode)

    def test_waits_for_dotnet_started_without_dn(self):
        self.processes.write_text("  123 dotnet build other\n")
        p = subprocess.Popen([DN, "build"], cwd=self.repo, env=self.env, stderr=subprocess.PIPE, text=True)
        time.sleep(1)
        self.assertIsNone(p.poll())
        self.processes.write_text("  123 dotnet run app\n")
        self.assertIn("waiting for dotnet started without dn", p.communicate(timeout=10)[1])
        self.assertEqual(0, p.returncode)

    def test_nested_call_does_not_deadlock(self):
        r = subprocess.run([DN, "--", "sh", "-c", f"{DN} build inner"], cwd=self.repo, env=self.env,
                           capture_output=True, text=True, timeout=10)
        self.assertIn("build inner", r.stdout)
        self.assertEqual(1, len(self.rows()))

    def test_picks_sdk_from_global_json(self):
        self.sdk("98.0", ".dotnet")
        (self.repo / "global.json").write_text('{ "sdk": { "version": "98.0.100" } }')
        self.assertIn("fake 98.0", self.dn("build").stdout)
        self.assertIn("fake 98.0", self.dn("--", "sh", "-c", "dotnet x").stdout)
        self.assertIn("fake 98.0", self.dn("--version").stdout)

    def test_impact_compares_labels_and_ignores_tuning_options(self):
        self.dn("--try", "before", "--times", "3", "build", "X", FAKE_SLEEP="0.6")
        self.dn("try", "faster", "nodes")
        self.dn("--times", "3", "build", "X", "-p:A=1", "-v", "q")
        self.dn("try", "--off")
        out = self.dn("impact").stdout
        self.assertEqual(1, len({r["key"] for r in self.rows()}))
        self.assertRegex(out, r"faster nodes\s+3 .* -\d+%\n")
        self.dn("build", "X")
        self.assertIsNone(self.rows()[-1]["label"])

    def test_a_b_alternates_and_reports(self):
        r = self.dn("--a", "one=echo 1 > v", "--b", "two=", "--times", "2", "build", "X")
        self.assertEqual(["one", "two", "one", "two"], [r["label"] for r in self.rows()])
        self.assertEqual(1, len({r["key"] for r in self.rows()}))
        self.assertIn("AGAINST FIRST", r.stdout)
        self.assertNotEqual(0, self.dn("--a", "one=x", "build").returncode)
        self.assertNotEqual(0, self.dn("--a", "one", "--b", "two", "build").returncode)

    def test_power_source_is_saved_and_a_difference_is_reported(self):
        for source, label in (("AC", "x"), ("Battery", "y")):
            (self.dir / "current/pmset").write_text(f"#!/bin/sh\necho \"Now drawing from '{source} Power'\"\n")
            (self.dir / "current/pmset").chmod(0o755)
            self.dn("--try", label, "build")
        self.assertEqual(["mains", "battery"], [r["power"] for r in self.rows()])
        self.assertIn("different power source", self.dn("impact").stdout)

    def test_database_from_before_power_was_saved(self):
        self.dn("build")
        db = sqlite3.connect(self.dir / "state/runs.db")
        db.execute("alter table runs drop column power")
        db.close()
        self.assertIn("ok", self.dn("history").stdout)
        self.dn("build")
        self.assertEqual(2, len(self.rows()))

    def test_before_runs_each_time_and_can_fail(self):
        self.dn("--before", "echo x >> n", "--times", "2", "build")
        self.assertEqual("x\nx\n", (self.repo / "n").read_text())
        self.assertEqual(4, self.dn("--before", "exit 4", "build").returncode)
        self.assertEqual(2, len(self.rows()))

    def test_unwritable_database_keeps_exit_code(self):
        (self.dir / "state").mkdir()
        (self.dir / "state/runs.db").write_text("not a database, but long enough to be rejected as one" * 20)
        r = self.dn("build")
        self.assertEqual(0, r.returncode)
        self.assertIn("could not save", r.stderr)

    def test_reports(self):
        self.dn("build", "X"), self.dn("build", "X")
        for args in (["history"], ["history", "1"], ["show", "1"], ["diff", "1", "2"], ["impact"], ["drop", "1"], []):
            r = self.dn(*args)
            self.assertEqual((0, ""), (r.returncode, r.stderr), args)
        self.assertEqual(1, len(self.rows()))
        self.assertNotEqual(0, self.dn("show", "99").returncode)
        self.assertNotIn("Traceback", self.dn("show").stderr)


if __name__ == "__main__":
    unittest.main()
