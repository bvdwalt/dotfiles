import fcntl
import os
import signal
import sqlite3
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

DN = os.environ.get("DN", str(Path.home() / ".local/bin/dn"))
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
        return subprocess.run([DN, *args], cwd=self.repo, env={**self.env, **env}, capture_output=True, text=True,
                              timeout=20)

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
        building = (
            "123 1 dotnet build other",
            "123 1 dotnet vstest a.dll",
            "123 1 /sdk/dotnet exec /sdk/10/MSBuild.dll a.csproj",
            "123 1 /sdk/dotnet /sdk/10/MSBuild.dll a.csproj",
            "123 1 dotnet run --project app",
            "123 1 dotnet run --project app\n124 123 /bin/sh -c generate-client /src/obj/Debug/client.cs",
        )
        waiting = []
        for index, processes in enumerate(building):
            listing = self.dir / f"processes-{index}"
            listing.write_text(processes + "\n")
            stub = self.dir / f"stub-{index}"
            stub.mkdir()
            (stub / "ps").write_text(f"#!/bin/sh\ncat {listing}\n")
            (stub / "ps").chmod(0o755)
            env = {**self.env, "PATH": f"{stub}:{self.env['PATH']}", "DN_HOME": str(self.dir / f"state-{index}")}
            p = subprocess.Popen([DN, "build"], cwd=self.repo, env=env, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.PIPE, text=True)
            waiting.append((processes, listing, p))
        time.sleep(1.5)
        states = [(processes, p.poll()) for processes, _, p in waiting]
        for _, listing, _ in waiting:
            listing.write_text("")
        errors = [p.communicate(timeout=10)[1] for _, _, p in waiting]
        for (processes, state), error in zip(states, errors):
            with self.subTest(processes):
                self.assertIsNone(state)
                self.assertIn("waiting for dotnet started without dn", error)

    def test_does_not_wait_for_long_lived_processes(self):
        for processes in (
            "123 1 dotnet run --project app\n124 123 /src/app/bin/Debug/net10.0/app",
            "123 1 dotnet run --project app\n124 123 /sdk/dotnet /src/app/bin/Release/net10.0/app.dll",
            "123 1 dotnet run app.cs\n124 123 /Users/me/Library/Application Support/dotnet/runfile/app-71/bin/debug/app",
            "123 1 dotnet run --project app\n124 123 /src/artifacts/bin/app/debug_net10.0/app",
            "123 1 dotnet watch --project app",
            "123 1 /sdk/dotnet exec /sdk/10/MSBuild.dll /nodemode:1 /nodeReuse:true",
            "123 1 /sdk/dotnet exec /sdk/10/Roslyn/bincore/VBCSCompiler.dll -pipename:x",
        ):
            with self.subTest(processes):
                self.processes.write_text(processes + "\n")
                self.assertNotIn("waiting", self.dn("build").stderr)

    def test_kill_reaches_every_process_except_build_servers(self):
        (self.dir / "current/ps").write_text("#!/bin/sh\n/bin/ps \"$@\" | grep -v 'dotnet [a-z]'\n")
        server = self.dir / "VBCSCompiler"
        server.write_text("#!/bin/sh\necho $$ > server; exec 3>&-; while :; do sleep 0.2; done\n")
        server.chmod(0o755)
        script = f"{server} & sh -c 'echo $$ > deep; sleep 30; true'; true"
        p = subprocess.Popen([DN, "--", "sh", "-c", script], cwd=self.repo, env=self.env)
        time.sleep(1.5)
        p.terminate()
        self.assertEqual(143, p.wait(timeout=15))
        pids = {name: int((self.repo / name).read_text()) for name in ("deep", "server")}
        alive = {name: self.alive(pid) for name, pid in pids.items()}
        for name, pid in pids.items():
            if alive[name]:
                os.kill(pid, signal.SIGKILL)
        self.assertEqual({"deep": False, "server": True}, alive)

    @staticmethod
    def alive(pid):
        try:
            os.kill(pid, 0)
            return True
        except ProcessLookupError:
            return False

    def start(self, *args):
        return subprocess.Popen([DN, *args], cwd=self.repo, env=self.env, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)

    def order_after(self, *processes):
        for p in processes:
            p.wait(timeout=20)
        return [r["command"] for r in self.rows()][2:]

    def test_shorter_run_goes_first(self):
        self.dn("--", "sleep", "2"), self.dn("--", "sleep", "0.1")
        holder = self.start("--", "sleep", "1.5")
        time.sleep(0.5)
        long = self.start("--", "sleep", "2")
        time.sleep(0.4)
        short = self.start("--", "sleep", "0.1")
        self.assertEqual(["sleep 1.5", "sleep 0.1", "sleep 2"], self.order_after(holder, long, short))

    def test_long_run_is_not_overtaken_forever(self):
        self.dn("--", "sleep", "1"), self.dn("--", "sleep", "0.1")
        holder = self.start("--", "sleep", "3")
        time.sleep(0.5)
        long = self.start("--", "sleep", "1")
        time.sleep(1.7)
        short = self.start("--", "sleep", "0.1")
        self.assertEqual(["sleep 3", "sleep 1", "sleep 0.1"], self.order_after(holder, long, short))

    def test_queue_lists_running_and_waiting_in_order(self):
        self.assertIn("empty", self.dn("queue").stdout)
        self.dn("--", "sleep", "2"), self.dn("--", "sleep", "0.1")
        holder = self.start("--", "sleep", "3")
        time.sleep(0.5)
        waiting = [self.start("--", "sleep", "2"), self.start("--", "sleep", "0.1"), self.start("--", "sleep", "0.2")]
        time.sleep(0.8)
        lines = self.dn("queue").stdout.splitlines()[1:]
        self.assertEqual(["sleep 3", "sleep 0.1", "sleep 2", "sleep 0.2"],
                         [next(c for c in ("sleep 3", "sleep 0.1", "sleep 2", "sleep 0.2") if f"  {c}  " in l) for l in lines])
        self.assertEqual(["running"] + ["waiting"] * 3, [line.split()[1] for line in lines])
        waiting[1].kill()
        waiting[1].wait()
        self.assertNotIn("sleep 0.1", self.dn("queue").stdout)
        self.assertEqual(["sleep 3", "sleep 2", "sleep 0.2"], self.order_after(holder, waiting[0], waiting[2]))
        self.assertIn("empty", self.dn("queue").stdout)

    def test_queue_shows_a_run_of_an_older_dn(self):
        self.dn("--", "true")
        with open(self.dir / "state/lock", "a+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            lock.truncate(0)
            lock.write("pid 7: dotnet build old (in /x)")
            lock.flush()
            self.assertIn("dotnet build old", self.dn("queue").stdout)
        self.assertIn("empty", self.dn("queue").stdout)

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
        self.assertRegex(out, r"faster nodes -p:A=1\s+3 .* -\d+%\n")
        self.dn("build", "X")
        self.assertIsNone(self.rows()[-1]["label"])

    def test_option_value_in_the_next_argument_is_part_of_the_option(self):
        for option in (["-p", "A=1"], ["--property", "A=1"], ["-v", "q"]):
            self.dn("build", "X", *option)
        self.assertEqual({"dotnet build X"}, {r["key"] for r in self.rows()})

    def test_runs_with_other_build_options_are_not_mixed(self):
        self.dn("build", "X")
        release = self.dn("build", "X", "-p:Configuration=Release")
        self.assertNotIn("last time", release.stderr)
        again = self.dn("build", "X", "-v", "q", "-p:Configuration=Release")
        self.assertIn("last time", again.stderr)
        self.assertIn("(run 2", again.stderr)
        self.dn("--try", "x", "build", "X", "-p:Configuration=Release")
        out = self.dn("impact").stdout
        self.assertRegex(out, r"\(no label\) +1 ")
        self.assertRegex(out, r"\(no label\) -p:Configuration=Release +2 ")
        self.assertRegex(out, r"x -p:Configuration=Release +1 ")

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

    def draw_from(self, source):
        (self.dir / "current/pmset").write_text(f"#!/bin/sh\necho \"Now drawing from '$(cat {self.dir}/source) Power'\"\n")
        (self.dir / "current/pmset").chmod(0o755)
        (self.dir / "source").write_text(source)

    def test_power_change_during_a_run_is_saved_and_not_comparable(self):
        script = self.repo / "work"
        for label, content in (("a", ""), ("b", f"echo Battery > {self.dir}/source"), ("c", "")):
            self.draw_from("AC")
            script.write_text(content)
            self.dn("--try", label, "--", "sh", "work")
        self.assertEqual([("mains", "mains"), ("mains", "battery"), ("mains", "mains")],
                         [(r["power"], r["power_end"]) for r in self.rows()])
        self.assertIn("mains to battery", self.dn("history").stdout)
        self.assertIn("mains to battery", self.dn("show", "2").stdout)
        flagged = [line.split()[0] for line in self.dn("impact").stdout.splitlines() if "different power source" in line]
        self.assertEqual(["b"], flagged)

    def test_last_time_prefers_the_same_power_source(self):
        self.draw_from("AC")
        self.dn("build", "X")
        self.draw_from("Battery")
        first_on_battery = self.dn("build", "X").stderr
        self.assertIn("(run 1,", first_on_battery)
        self.assertIn("different power source", first_on_battery)
        self.draw_from("AC")
        on_mains = self.dn("build", "X").stderr
        self.assertIn("(run 1,", on_mains)
        self.assertIn("median of 1 earlier", on_mains)
        self.assertNotIn("different power source", on_mains)

    def test_estimate_prefers_the_same_power_source(self):
        for source in ("AC", "Battery"):
            self.draw_from(source)
            self.dn("--", "sleep", "1.5")
        with sqlite3.connect(self.dir / "state/runs.db") as db:
            db.execute("update runs set seconds = case power when 'mains' then 100 else 500 end")
        db.close()
        for source, expected in (("AC", "~1m40s (earlier runs)"), ("Battery", "~8m20s (earlier runs)")):
            self.draw_from(source)
            run = self.start("--", "sleep", "1.5")
            time.sleep(0.8)
            self.assertIn(expected, self.dn("queue").stdout)
            run.wait(timeout=10)
            with sqlite3.connect(self.dir / "state/runs.db") as db:
                db.execute("delete from runs where id = 3")
            db.close()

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
