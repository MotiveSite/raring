#!/usr/bin/env python3
"""Host-local scripts/heavy behavior; private fixtures, no live pool locks.

Run inside a normal heavy slot. The queue and scopes below are mocks; real
queue/scope integration is covered by scripts/test-bg.sh.
"""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import unittest


HEAVY = Path(__file__).resolve().with_name("heavy")
HOSTS = ("builderone", "buildertwo", "builderthree")
LIMITS = "SLOTS=2\nTHREADS=3\nMEMORY_GB=4\n"


class HeavyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="raring-heavy-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.pool = self.root / "private pool"
        self.pool.mkdir()
        self.config = self.root / "pool.env"
        self.config.write_text(LIMITS)
        self.calls = self.root / "queue.jsonl"
        self.runs = self.root / "runs.jsonl"
        self.scopes = self.root / "scopes.jsonl"
        self.queue = self.bin / "queue"
        self.executable(self.bin / "hostname", '#!/usr/bin/env bash\nprintf "%s\\n" "$TEST_HOST"\n')
        self.executable(self.queue, f"#!{sys.executable}\n" + '''import json, os, sys
with open(os.environ["QUEUE_CALLS"], "a") as f:
    f.write(json.dumps({"args": sys.argv[1:], "env": dict(os.environ)}) + "\\n")
args = sys.argv[1:]
exclusive = "--all" in args
args = args[args.index("--") + 1:]
os.environ["HEAVY_SLOTS_HELD"] = "2" if exclusive else "1"
os.environ["HEAVY_SLOT_IDS"] = "1,2" if exclusive else "1"
os.execv(args[0], args)
''')
        self.command = [sys.executable, "-c", '''import json, os
with open(os.environ["COMMAND_RUNS"], "a") as f:
    f.write(json.dumps(dict(os.environ)) + "\\n")
''']
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith(("HEAVY_", "RARING_HEAVY_"))
            and not key.endswith(("_HEAVY_DIR", "_HEAVY_ENV"))
            and key not in ("VITEST_MAX_WORKERS", "UI_JOBS", "CARGO_BUILD_JOBS")
        }
        self.env.update(
            HOME=str(self.home), PATH=f"{self.bin}:{os.environ['PATH']}",
            TEST_HOST=HOSTS[0], HEAVY_POOL_DIR=str(self.pool),
            HEAVY_POOL_ENV=str(self.config), HEAVY_SLOT=str(self.queue),
            HEAVY_NO_SCOPE="1", QUEUE_CALLS=str(self.calls),
            COMMAND_RUNS=str(self.runs), SCOPE_CALLS=str(self.scopes),
        )

    @staticmethod
    def executable(path, source):
        path.write_text(source)
        path.chmod(0o755)

    @staticmethod
    def records(path):
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def invoke(self, options=(), changes=None, command=True):
        env = self.env.copy()
        for key, value in (changes or {}).items():
            if value is None:
                env.pop(key, None)
            else:
                env[key] = str(value)
        return subprocess.run(
            [str(HEAVY), *options, *(self.command if command else [])],
            cwd=self.root, env=env, text=True, capture_output=True, timeout=10,
        )

    def clear_records(self):
        self.calls.unlink(missing_ok=True)
        self.runs.unlink(missing_ok=True)
        self.scopes.unlink(missing_ok=True)

    def assert_refused(self, result, diagnostic):
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn(diagnostic, result.stderr)
        self.assertEqual(self.records(self.calls), [], "queue must not be invoked")
        self.assertEqual(self.records(self.runs), [], "command must not execute")

    def assert_ran_once(self, result, queued=True):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.records(self.calls)), int(queued))
        runs = self.records(self.runs)
        self.assertEqual(len(runs), 1, "command must execute exactly once")
        return runs[0]

    def test_queue_log_covers_admission_and_exclusive_give_up_but_not_nested_work(self):
        log = self.root / "queue.log"
        env = {"RARING_HEAVY_QUEUE_LOG": log}
        for options in ([], ["--exclusive"]):
            self.assert_ran_once(self.invoke(options, env))
            start, end = [line.split() for line in log.read_text().splitlines()]
            self.assertEqual([start[0], end[0]], ["start", "end"])
            self.assertEqual(start[1], end[1])
            self.assertLessEqual(float(start[2]), float(end[2]))
            self.clear_records()
            log.unlink()
        self.assert_ran_once(self.invoke(changes={**env, "RARING_HEAVY_SLOT": "1"}), queued=False)
        self.assertFalse(log.exists())
        self.executable(self.queue, "#!/usr/bin/env bash\nexit 75\n")
        result = self.invoke(["--exclusive"], env)
        self.assertEqual(result.returncode, 75, result.stderr)
        self.assertEqual([line.split()[0] for line in log.read_text().splitlines()], ["start", "end"])

    def test_defaults_are_host_local_and_missing_config_never_touches_pool(self):
        # Missing config is checked first, so selection of /tmp/<host>-heavy
        # is observable without reading, creating or locking any live pool.
        for host in HOSTS:
            with self.subTest(host=host):
                result = self.invoke(changes={
                    "TEST_HOST": host, "HEAVY_POOL_DIR": None, "HEAVY_POOL_ENV": None,
                })
                self.assert_refused(result, f"{self.home}/.config/{host}-heavy/env (pool /tmp/{host}-heavy)")

    def test_default_config_with_private_directory_runs_on_every_host(self):
        for host in HOSTS:
            with self.subTest(host=host):
                self.clear_records()
                config = self.home / ".config" / f"{host}-heavy" / "env"
                config.parent.mkdir(parents=True)
                config.write_text(LIMITS)
                run = self.assert_ran_once(self.invoke(changes={
                    "TEST_HOST": host, "HEAVY_POOL_DIR": None, "HEAVY_POOL_ENV": None,
                    "HEAVY_DIR": self.pool,
                }))
                self.assertEqual(run["HEAVY_POOL_DIR"], str(self.pool))
                self.assertEqual(run["HEAVY_POOL_ENV"], str(config))
                self.assertEqual(run[f"{host.upper()}_HEAVY_DIR"], str(self.pool))
                self.assertEqual(run[f"{host.upper()}_HEAVY_ENV"], str(config))

    def test_generic_overrides_local_legacy_and_heavy_dir(self):
        for host in HOSTS:
            with self.subTest(host=host):
                self.clear_records()
                run = self.assert_ran_once(self.invoke(changes={
                    "TEST_HOST": host, "HEAVY_DIR": self.root / "wrong-dir",
                    f"{host.upper()}_HEAVY_DIR": self.root / "wrong-legacy-dir",
                    f"{host.upper()}_HEAVY_ENV": self.root / "wrong-legacy-env",
                }))
                queued = self.records(self.calls)[0]["env"]
                for env in (run, queued):
                    self.assertEqual(env["HEAVY_POOL_DIR"], str(self.pool))
                    self.assertEqual(env["HEAVY_POOL_ENV"], str(self.config))

    def test_local_legacy_overrides_heavy_dir_including_host_compatibility(self):
        for host in HOSTS:
            with self.subTest(host=host):
                self.clear_records()
                run = self.assert_ran_once(self.invoke(changes={
                    "TEST_HOST": host, "HEAVY_POOL_DIR": None, "HEAVY_POOL_ENV": None,
                    "HEAVY_DIR": self.root / "wrong-dir",
                    f"{host.upper()}_HEAVY_DIR": self.pool,
                    f"{host.upper()}_HEAVY_ENV": self.config,
                }))
                self.assertEqual(run["HEAVY_POOL_DIR"], str(self.pool))
                self.assertEqual(run["HEAVY_POOL_ENV"], str(self.config))

    def test_foreign_legacy_settings_never_select_the_pool(self):
        for host in HOSTS:
            with self.subTest(host=host):
                foreign = next(other for other in HOSTS if other != host)
                self.assert_refused(self.invoke(changes={
                    "TEST_HOST": host, "HEAVY_POOL_DIR": None, "HEAVY_POOL_ENV": None,
                    f"{foreign.upper()}_HEAVY_DIR": self.pool,
                    f"{foreign.upper()}_HEAVY_ENV": self.config,
                }), f"{self.home}/.config/{host}-heavy/env (pool /tmp/{host}-heavy)")

    def test_limits_and_lower_browser_settings_survive_queue_reentry(self):
        run = self.assert_ran_once(self.invoke(changes={
            "VITEST_MAX_WORKERS": "1", "UI_JOBS": "1", "CARGO_BUILD_JOBS": "2",
            "NIX_CONFIG": "sandbox = true\nmax-jobs = 90\ncores = 90",
        }))
        # The caller's lower compile cap stands through the queue's reentry; the
        # test thread caps are the slot's, not the caller's.
        self.assertEqual(run["CARGO_BUILD_JOBS"], "2")
        for key in ("RUST_TEST_THREADS", "NEXTEST_TEST_THREADS"):
            self.assertEqual(run[key], "3")
        self.assertEqual(run["VITEST_MAX_WORKERS"], "1")
        self.assertEqual(run["UI_JOBS"], "1")
        self.assertEqual(run["NIX_CONFIG"], "sandbox = true\nmax-jobs = 1\ncores = 2")
        # An invalid or higher caller value is capped at THREADS.
        for value in ("junk", "0", "9"):
            with self.subTest(value=value):
                self.clear_records()
                run = self.assert_ran_once(self.invoke(changes={"CARGO_BUILD_JOBS": value}))
                self.assertEqual(run["CARGO_BUILD_JOBS"], "3")

    def test_slots_scale_threads_and_ask_the_queue_for_that_many(self):
        run = self.assert_ran_once(self.invoke(("--slots", "2")))
        # The queue is asked for two slots, and the job gets two slots' threads:
        # THREADS=3 in the private pool, so 6, and browsers are still at most
        # THREADS / 2 of that.
        self.assertEqual(self.records(self.calls)[0]["args"][:2], ["--slots", "2"])
        self.assertEqual(run["NEXTEST_TEST_THREADS"], "6")
        self.assertEqual(run["HEAVY_SLOTS_HELD"], "1")

    def test_slots_refuses_junk_zero_and_the_holds_it_would_contradict(self):
        for options in (("--slots", "0"), ("--slots", "junk"), ("--slots", "2", "--no-slot")):
            with self.subTest(options=options):
                result = self.invoke(options)
                self.assertEqual(result.returncode, 2)
                self.assertIn("exclusive" if "--no-slot" in options else "positive number", result.stderr)

    def test_memory_gb_goes_to_the_queue_alone_and_composes_in_any_order(self):
        # --memory-gb N is the queue's: a start is charged what its
        # job declared instead of a whole MEMORY_GB until it grows, and the job's
        # own cap stays MEMORY_GB times its slots. It goes before the `--` once and
        # never past it, and leads the command in any order with the other options,
        # so `--priority --memory-gb 8` cannot lose the declaration.
        for lead in ((), ("--priority",), ("--slots", "2"), ("--priority", "--slots", "2")):
            with self.subTest(lead=lead):
                self.clear_records()
                run = self.assert_ran_once(self.invoke((*lead, "--memory-gb", "8")))
                args = self.records(self.calls)[0]["args"]
                self.assertEqual(args.count("--memory-gb"), 1, args)
                self.assertEqual(args[args.index("--memory-gb") + 1], "8")
                self.assertIn("--memory-gb", args[:args.index("--")], args)
                self.assertNotIn("--memory-gb", args[args.index("--") + 1:], args)
                # It never touches the job's own thread caps, which stay the slots'.
                self.assertEqual(run["NEXTEST_TEST_THREADS"], "6" if "--slots" in lead else "3")
        # And it composes the other way round too, since the options lead the job.
        self.clear_records()
        self.assert_ran_once(self.invoke(("--memory-gb", "8", "--priority")))
        args = self.records(self.calls)[0]["args"]
        self.assertEqual(args[:3], ["--memory-gb", "8", "--"], args)

    def test_memory_gb_composes_with_exclusive_but_not_with_no_slot(self):
        # Every slot is still admission: an --exclusive hold is charged what its job
        # declared, so rust-timing's timed run can say both. A --no-slot job is not
        # admitted at all, so a figure there would be quietly ignored: refused.
        self.clear_records()
        self.assert_ran_once(self.invoke(("--exclusive", "--memory-gb", "6")))
        args = self.records(self.calls)[0]["args"]
        self.assertEqual(args.count("--memory-gb"), 1, args)
        self.assertEqual(args[args.index("--memory-gb") + 1], "6")
        self.assertIn("--all", args)
        for options in (("--no-slot", "--memory-gb", "6"), ("--memory-gb", "6", "--no-slot")):
            with self.subTest(options=options):
                self.clear_records()
                self.assert_refused(self.invoke(options), "--no-slot takes no slot")

    def test_memory_gb_refuses_junk_zero_and_a_repeat(self):
        for options in (("--memory-gb", "0"), ("--memory-gb", "junk"),
                        ("--memory-gb",), ("--memory-gb", "-1"), ("--memory-gb", "2.5")):
            with self.subTest(options=options):
                result = self.invoke(options)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("positive whole number", result.stderr)
        # A second one is a duplicate flag, not a second figure: refused as usage.
        result = self.invoke(("--memory-gb", "3", "--memory-gb", "4"))
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("Usage:", result.stderr)

    def test_an_undeclared_job_says_what_it_will_be_charged(self):
        # A step with no figure must not cost a whole slot in silence: the line names
        # the pool's MEMORY_GB (4 in this fixture) and how to declare a figure.
        self.clear_records()
        result = self.invoke()
        self.assert_ran_once(result)
        self.assertIn("no memory declared", result.stderr)
        self.assertIn("4G", result.stderr)
        self.assertIn("--memory-gb", result.stderr)
        # And a job that does declare one says nothing of the kind.
        self.clear_records()
        declared = self.invoke(("--memory-gb", "2"))
        self.assert_ran_once(declared)
        self.assertNotIn("no memory declared", declared.stderr)

    def test_the_job_may_carry_the_wrapper_option_names_in_its_own_argv(self):
        # Only the words before the command are the wrapper's. A job's own argv
        # may hold --memory-gb, --slots, --exclusive, --no-slot or --priority, and
        # `scripts/heavy echo --memory-gb 3 --exclusive` must run echo with them:
        # scanning past the command read them as flags and refused to run.
        job = [sys.executable, "-c",
               'import json, os, sys\n'
               'with open(os.environ["COMMAND_RUNS"], "a") as f:\n'
               '    f.write(json.dumps({"argv": sys.argv[1:], "env": dict(os.environ)}) + "\\n")\n',
               "--memory-gb", "3", "--slots", "2", "--exclusive", "--no-slot", "--priority"]
        for lead in ((), ("--priority",), ("--slots", "2"), ("--memory-gb", "6"),
                     ("--no-slot",), ("--exclusive",), ("--slots", "2", "--memory-gb", "6")):
            with self.subTest(lead=lead):
                self.clear_records()
                result = subprocess.run(
                    [str(HEAVY), *lead, *job], cwd=self.root, env=self.env,
                    text=True, capture_output=True, timeout=10)
                run = self.assert_ran_once(result, queued=not lead or lead[0] != "--no-slot")
                # Untouched, in the order given, and still the job's own words.
                tail = run["argv"][-7:]
                self.assertEqual(tail, ["--memory-gb", "3", "--slots", "2", "--exclusive",
                                        "--no-slot", "--priority"], run["argv"])
                # And the wrapper's own leading words did not reach it.
                for word in lead:
                    self.assertNotIn(word, run["argv"][:-7], run["argv"])

    def test_an_exported_option_named_variable_is_not_a_duplicate_flag(self):
        # The loop's own variables are shell variables, not flags. A caller with
        # `priority=1` or `mode=--exclusive` exported (a shell that reused the
        # name, an inherited environment) must not make --priority look like a
        # second one and exit 2.
        leaks = {"priority": "1", "mode": "--exclusive",
                 "wanted_slots": "9", "hold_arg": "--no-slot"}
        for options, changes, queued in [
            (("--priority",), {}, True),
            ((), {}, True),
            (("--memory-gb", "6"), {}, True),
            (("--slots", "2", "--memory-gb", "6"), {}, True),
            (("--no-slot",), {}, False),
            (("--exclusive",), {}, True),
        ]:
            with self.subTest(options=options, leaks=leaks):
                self.clear_records()
                run = self.assert_ran_once(
                    self.invoke(options, leaks), queued=queued)
                # A --no-slot job holds none, so it has no marker at all.
                if options != ("--no-slot",):
                    self.assertEqual(
                        run["HEAVY_SLOTS_HELD"], "2" if options == ("--exclusive",) else "1")
                if options == ("--priority",):
                    self.assertEqual(run["HEAVY_SLOT_PRIORITY"], "1")

    def test_normal_priority_exclusive_noslot_and_nested_execute_once(self):
        cases = [
            ((), {}, True), (("--priority",), {}, True),
            (("--exclusive",), {}, True), (("--no-slot",), {}, False),
            ((), {"RARING_HEAVY_SLOT": "1", "HEAVY_SLOTS_HELD": "1"}, False),
            (("--no-slot",), {"RARING_HEAVY_SLOT": "noslot"}, False),
            ((), {"RARING_HEAVY_SLOT": "noslot"}, True),
            ((), {"HEAVY_SLOTS_HELD": "1", "HEAVY_SLOT_IDS": "1"}, False),
            (("--exclusive",), {"RARING_HEAVY_EXCLUSIVE": "1", "RARING_HEAVY_SLOT": "all"}, False),
        ]
        for options, changes, queued in cases:
            with self.subTest(options=options, changes=changes):
                self.clear_records()
                run = self.assert_ran_once(self.invoke(options, changes), queued)
                if options == ("--priority",):
                    self.assertEqual(self.records(self.calls)[0]["env"]["HEAVY_SLOT_PRIORITY"], "1")
                    self.assertEqual(run["HEAVY_SLOT_PRIORITY"], "1")
                if options == ("--exclusive",) and queued:
                    self.assertEqual(self.records(self.calls)[0]["args"][0], "--all")
                    self.assertEqual(run["HEAVY_SLOTS_HELD"], "2")

    def test_queue_diagnostics_do_not_probe_free_slots(self):
        (self.pool / "queue").mkdir()
        (self.pool / "queue" / "older-ticket").touch()
        run = self.invoke()
        self.assert_ran_once(run)
        self.assertIn("1 waiting, 0/2 slots held", run.stderr)
        self.assertFalse((self.pool / "slot1").exists())

    def test_memory_cap_is_read_from_config_for_normal_noslot_and_exclusive(self):
        # A private Unix socket satisfies the wrapper's scope availability
        # probe. Mock systemd records the requested cap, then runs the command.
        runtime = self.root / "runtime"
        (runtime / "systemd").mkdir(parents=True)
        sock = socket.socket(socket.AF_UNIX)
        self.addCleanup(sock.close)
        sock.bind(str(runtime / "systemd" / "private"))
        self.executable(self.bin / "systemd-run", f"#!{sys.executable}\n" + '''import json, os, sys
with open(os.environ["SCOPE_CALLS"], "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
args = sys.argv[sys.argv.index("--") + 1:]
os.execvp(args[0], args)
''')
        self.executable(self.bin / "systemctl", "#!/usr/bin/env bash\nexit 0\n")
        for options, cap in [((), "4G"), (("--no-slot",), "4G"), (("--exclusive",), "8G")]:
            with self.subTest(options=options):
                self.clear_records()
                self.assert_ran_once(self.invoke(options, {
                    "HEAVY_NO_SCOPE": None, "XDG_RUNTIME_DIR": runtime,
                }), queued=options != ("--no-slot",))
                scopes = self.records(self.scopes)
                self.assertEqual(len(scopes), 1)
                self.assertIn(f"MemoryMax={cap}", scopes[0])

    def test_missing_scratch_is_recreated_on_all_execution_paths(self):
        modes = [
            ((), {}, True), (("--priority",), {}, True),
            (("--exclusive",), {}, True), (("--no-slot",), {}, False),
            ((), {"RARING_HEAVY_SLOT": "1", "HEAVY_SLOTS_HELD": "1"}, False),
            (("--no-slot",), {"RARING_HEAVY_SLOT": "noslot"}, False),
            ((), {"RARING_HEAVY_SLOT": "noslot"}, True),
            ((), {"HEAVY_SLOTS_HELD": "1", "HEAVY_SLOT_IDS": "1"}, False),
            (("--exclusive",), {"RARING_HEAVY_EXCLUSIVE": "1", "RARING_HEAVY_SLOT": "all"}, False),
            (("--exclusive-job",), {"HEAVY_SLOTS_HELD": "2"}, False),
        ]
        for index, (options, inherited, queued) in enumerate(modes):
            with self.subTest(options=options, inherited=inherited):
                self.clear_records()
                pool = self.root / f"reboot pool {index}"
                self.assertFalse(pool.exists())
                result = self.invoke(options, inherited | {"HEAVY_POOL_DIR": pool})
                run = self.assert_ran_once(result, queued)
                self.assertTrue(pool.is_dir())
                # Diagnostics must not open a slot in front of the queue's
                # head; only the queue may create or lock admission files.
                self.assertNotIn("No such file or directory", result.stderr)
                self.assertFalse((pool / "slot1").exists())
                environments = [run, *(call["env"] for call in self.records(self.calls))]
                for env in environments:
                    self.assertEqual(env["HEAVY_POOL_DIR"], str(pool))
                    self.assertEqual(env["HEAVY_POOL_ENV"], str(self.config))

    def test_status_recreates_missing_scratch_without_queueing(self):
        pool = self.root / "reboot pool"
        result = self.invoke(("--status",), {"HEAVY_POOL_DIR": pool}, command=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(pool.is_dir())
        self.assertIn(f"pool {pool} (config {self.config})", result.stdout)
        self.assertIn("held 0, waiting 0", result.stdout)
        self.assertEqual(list(pool.iterdir()), [], "status must not open slot files")
        self.assertEqual(self.records(self.calls), [])
        self.assertEqual(self.records(self.runs), [])

    def test_required_setup_fails_closed_on_all_execution_paths(self):
        modes = [
            ((), {}), (("--no-slot",), {}), (("--exclusive",), {}),
            ((), {"RARING_HEAVY_SLOT": "1"}),
            (("--no-slot",), {"RARING_HEAVY_SLOT": "noslot"}),
            ((), {"HEAVY_SLOTS_HELD": "1", "HEAVY_SLOT_IDS": "1"}),
            (("--exclusive",), {"RARING_HEAVY_EXCLUSIVE": "1"}),
            (("--exclusive-job",), {"HEAVY_SLOTS_HELD": "2"}),
            (("--status",), {}),
        ]
        absent = self.root / "must not create"
        broken = [
            ({"HEAVY_POOL_DIR": self.config}, "pool directory unavailable"),
            ({"HEAVY_POOL_ENV": self.root / "absent.env"}, "pool config unavailable"),
            ({"HEAVY_POOL_ENV": self.root}, "pool config unavailable"),
            ({"HEAVY_SLOT": self.root / "absent-queue"}, "no fair queue"),
            ({"HEAVY_SLOT": self.config}, "no fair queue"),
            ({"HEAVY_SLOT": self.root}, "no fair queue"),
        ]
        for options, inherited in modes:
            for changes, diagnostic in broken:
                with self.subTest(options=options, inherited=inherited, broken=changes):
                    self.assert_refused(self.invoke(options, {
                        "HEAVY_POOL_DIR": absent, **inherited, **changes,
                    }), diagnostic)
                    self.assertFalse(absent.exists(), "invalid setup must not create scratch")
                    self.assertEqual(self.config.read_text(), LIMITS, "invalid existing path must not be replaced")

    def test_missing_and_invalid_limits_never_execute_even_nested_or_noslot(self):
        configs = [""]
        for key in ("SLOTS", "THREADS", "MEMORY_GB"):
            configs.append("".join(line + "\n" for line in LIMITS.splitlines() if not line.startswith(key + "=")))
            for value in ("0", "-1", "1.5", "junk", "", "999999999999999999999999999", "08", "$(touch nope)"):
                configs.append(LIMITS + f"{key}={value}\n")
        absent = self.root / "must not create"
        for config in configs:
            self.config.write_text(config)
            for options, changes in [
                ((), {}), (("--no-slot",), {}),
                ((), {"RARING_HEAVY_SLOT": "1"}),
                (("--exclusive-job",), {"HEAVY_SLOTS_HELD": "2"}),
                (("--status",), {}),
            ]:
                with self.subTest(config=config, options=options, changes=changes):
                    self.assert_refused(self.invoke(options, {
                        "HEAVY_POOL_DIR": absent, **changes,
                    }), str(self.config))
                    self.assertFalse(absent.exists(), "invalid config must not create scratch")

    def test_status_uses_same_resolution_and_never_queues(self):
        (self.pool / "held").mkdir()
        (self.pool / "queue").mkdir()
        (self.pool / "held" / "slot1-fixture").write_text("project=synthetic\n")
        for host in HOSTS:
            with self.subTest(host=host):
                result = self.invoke(("--status",), {"TEST_HOST": host}, command=False)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"pool {self.pool} (config {self.config})", result.stdout)
                self.assertIn("slot1-fixture synthetic", result.stdout)
                self.assertIn("held 1, waiting 0", result.stdout)
                self.assertEqual(self.records(self.calls), [])
        self.config.write_text("THREADS=3\nMEMORY_GB=4\n")
        self.assert_refused(self.invoke(("--status",), command=False), "needs SLOTS")


MEMORY_TABLE = HEAVY.with_name("heavy-memory.sh")
SCRIPTS = HEAVY.parent


def memory_figures(source):
    """Class -> (GB, adjacent measurement comment) from the shared table."""
    figures = {}
    for comment, names, gb in re.findall(
            r"((?:^  # [^\n]*\n)*)^  ([\w|-]+)\) echo (\d+);;$", source, re.M):
        figures.update({name: (int(gb), comment) for name in names.split("|")})
    return figures


def shell_heavy_calls(source):
    """Find direct wrapper calls, including quoted paths and continuations."""
    command = re.compile(
        r"""(?:["']?(?:[\w./$\{\}-]*/)?scripts/heavy["']?|"\$\([^"\n]*(?:"[^"\n]*"[^"\n]*)*\)/heavy")(?=\s|$)""")
    pending = ""
    for lineno, line in enumerate(source.splitlines(), 1):
        if not pending:
            start = lineno
        if line.endswith("\\"):
            pending += line[:-1] + " "
            continue
        line = (pending + line).strip()
        pending = ""
        if line.startswith(("#", "printf ", "echo ")) or re.match(r"^\w+=\(", line):
            continue
        for match in command.finditer(line):
            # A path in a quoted diagnostic or a dependency list is not a call.
            if re.search(r"""\b(?:printf|echo)\s+["'][^;]*$""", line[:match.start()]):
                continue
            yield start, line[match.end():].strip()
            break


def undeclared_calls(calls):
    return [line for line, args in calls
            if not re.search(r"(?:^|\s)--(?:memory-gb|no-slot|status)(?=\s|$)", args)
            and not re.search(r"# heavy-memory-exempt: \S", args)]


class DeclaredMemoryTests(unittest.TestCase):
    def setUp(self):
        self.table = MEMORY_TABLE.read_text() if MEMORY_TABLE.exists() else ""
        self.figures = memory_figures(self.table)

    def test_watch_jobs_have_measured_headroom(self):
        self.assertEqual(set(self.figures), {"watch-app-tests", "watch-build", "watch-sim"})
        for name, (gb, comment) in self.figures.items():
            with self.subTest(job=name):
                peak = re.search(r"Peak ([\d.]+) (GiB|MiB)", comment)
                self.assertIsNotNone(peak)
                self.assertRegex(comment, r"\b20\d\d-\d\d-\d\d\b")
                value = float(peak[1]) / (1024 if peak[2] == "MiB" else 1)
                self.assertGreaterEqual(gb, value * 1.3)
                self.assertLessEqual(gb, 16)

    def test_shell_heavy_calls_declare_memory(self):
        missing = []
        scanned = 0
        for path in sorted(SCRIPTS.iterdir()):
            if not path.is_file():
                continue
            with path.open(errors="replace") as file:
                first = file.readline()
                if "bash" not in first and path.suffix != ".sh":
                    continue
                # These tests exercise the undecorated wrapper in a private pool.
                if path.name in {"heavy", "test-bg.sh", "test-heavy.py",
                                 "test-check-runs.sh", "test-check-plan-files.sh"}:
                    continue
                source = first + file.read()
            calls = list(shell_heavy_calls(source))
            scanned += len(calls)
            missing.extend(f"{path.name}:{line}" for line in undeclared_calls(calls))
        self.assertGreater(scanned, 0, "no shell calls found; check the scan")
        self.assertEqual(missing, [], "declare --memory-gb or document the exemption at the call")

    def test_shell_call_scan_detects_an_undeclared_job(self):
        self.assertEqual(undeclared_calls(shell_heavy_calls(
            'exec scripts/heavy cargo check\n'
            'cd app && "../scripts/heavy" npm ci\n'
            'exec scripts/heavy --no-slot sh -c true\n'
            'exec scripts/heavy \\\n --memory-gb 3 cargo check\n'
            'exec scripts/heavy cargo check # heavy-memory-exempt: fixture\n')), [1, 2])

if __name__ == "__main__":
    unittest.main(verbosity=2)
