#!/usr/bin/env python3
"""scripts/heavy-queue on private pools, with real processes and no fixed waits.

Every wait is on something the queue or a fixture does: a line on a waiter's stderr
(it prints why it is not admitted the moment it queues), a fixture job's own output, or
a FIFO the job blocks on until the test lets it go. The jobs never take a slot in the
live pool.
"""
import fcntl
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest

QUEUE = Path(__file__).resolve().with_name('heavy-queue')
# A job: record its start, block until its FIFO is written, record its end.
JOB = 'echo "$1 start" >> "$3"; read _ < "$2"; echo "$1 end" >> "$3"'


class Waiter:
    """A queue process and what it has said on stderr."""

    def __init__(self, proc):
        self.proc = proc

    def line(self):
        """The next stderr line, blocking until the queue prints it."""
        return self.proc.stderr.readline()

    def finish(self):
        self.proc.stderr.read()
        return self.proc.wait()


class QueueTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix='raring-heavy-queue-'))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.pool = self.root / 'pool'
        self.config = self.root / 'pool.env'
        self.log = self.root / 'log'
        self.log.touch()
        self.started = []
        self.addCleanup(self.stop_everything)
        self.write_config('SLOTS=1\nMEMORY_GB=4\n')
        self.env = dict(os.environ, HEAVY_POOL_DIR=str(self.pool), HEAVY_POOL_ENV=str(self.config),
                        HEAVY_SLOT_POLL='0.05')
        for name in ('HEAVY_SLOTS_HELD', 'HEAVY_SLOT_IDS', 'HEAVY_SLOT_PRIORITY', 'HEAVY_SLOT_MAX_WAIT',
                     'HEAVY_SLOT_KEEP_FSYNC', 'HEAVY_MEMINFO', 'LD_PRELOAD'):
            self.env.pop(name, None)

    def stop_everything(self):
        for proc in self.started:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()
            for stream in (proc.stdout, proc.stderr):
                if stream:
                    stream.close()

    def write_config(self, text):
        self.config.write_text(text)

    def start(self, *args, env=None):
        proc = subprocess.Popen([str(QUEUE), *args], env={**self.env, **(env or {})}, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        self.started.append(proc)
        return Waiter(proc)

    def fifo(self, name):
        path = self.root / f'{name}.fifo'
        os.mkfifo(path)
        return path

    def gated(self, name, *options, env=None):
        """A job that blocks until release(name), and the waiter running it."""
        fifo = self.fifo(name)
        return self.start(*options, '--', 'sh', '-c', JOB, 'sh', name, str(fifo), str(self.log), env=env)

    def release(self, name):
        with open(self.root / f'{name}.fifo', 'w') as gate:
            gate.write('go\n')

    def order(self):
        return self.log.read_text().split('\n')[:-1]

    def admitted(self, waiter):
        self.assertRegex(waiter.line(), r'slots? [\d,]+ after')

    def holder(self, name, *options):
        """A job holding its slot: admitted, and its start recorded."""
        waiter = self.gated(name, *options)
        self.admitted(waiter)
        return waiter

    def test_waiters_start_in_the_order_they_arrived_and_never_together(self):
        a = self.holder('a')
        b = self.gated('b')
        self.assertIn('slots', b.line())  # the head waits for a slot
        c = self.gated('c')
        self.assertIn('queue (1 ahead)', c.line())
        self.release('a')
        self.assertEqual(a.finish(), 0)
        self.admitted(b)
        self.release('b')
        self.assertEqual(b.finish(), 0)
        self.admitted(c)
        self.release('c')
        self.assertEqual(c.finish(), 0)
        self.assertEqual(self.order(), ['a start', 'a end', 'b start', 'b end', 'c start', 'c end'])

    def test_two_slots_run_two_jobs_and_the_third_waits(self):
        self.write_config('SLOTS=2\nMEMORY_GB=4\n')
        a, b = self.holder('a'), self.holder('b')
        c = self.gated('c')
        self.assertIn('slots', c.line())
        self.release('a')
        self.assertEqual(a.finish(), 0)
        self.admitted(c)
        self.release('b')
        self.release('c')
        self.assertEqual((b.finish(), c.finish()), (0, 0))
        self.assertLess(self.order().index('a end'), self.order().index('c start'))

    def test_every_slot_job_gets_all_the_ids_and_waits_for_the_running_job(self):
        self.write_config('SLOTS=2\nMEMORY_GB=4\n')
        a = self.holder('a')
        every = self.start('--all', '--', 'sh', '-c', 'echo "held $HEAVY_SLOTS_HELD ids $HEAVY_SLOT_IDS"')
        self.assertIn('slots', every.line())
        self.release('a')
        a.finish()
        self.assertRegex(every.line(), r'slots 1,2 after')
        self.assertEqual(every.proc.stdout.read(), 'held 2 ids 1,2\n')
        self.assertEqual(every.finish(), 0)

    def test_a_job_gets_its_status_and_its_slot_ends_with_it(self):
        waiter = self.start('--', 'sh', '-c', 'exit 3')
        self.assertEqual(waiter.finish(), 3)
        waiter = self.start('--', 'sh', '-c', 'kill -KILL $$')
        self.assertEqual(waiter.finish(), 128 + signal.SIGKILL)
        with open(self.pool / 'slot1', 'w') as slot:
            fcntl.flock(slot, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_a_command_that_cannot_run_is_127_and_frees_the_slot(self):
        waiter = self.start('--', str(self.root / 'absent'))
        self.assertEqual(waiter.finish(), 127)
        self.assertEqual(list((self.pool / 'held').iterdir()), [])

    def test_a_daemon_the_job_leaves_behind_does_not_keep_the_slot(self):
        fifo = self.fifo('daemon')
        waiter = self.start('--', 'sh', '-c', 'cat > /dev/null 2>&1 < "$1" & echo started', 'sh', str(fifo))
        self.assertEqual(waiter.finish(), 0)
        with open(self.pool / 'slot1', 'w') as slot:
            fcntl.flock(slot, fcntl.LOCK_EX | fcntl.LOCK_NB)  # raises if the daemon still holds it
        with open(fifo, 'w') as gate:
            gate.write('go\n')

    def test_a_killed_holder_and_a_killed_waiter_leave_nothing_behind(self):
        a = self.holder('a')
        b = self.gated('b')
        b.line()
        c = self.gated('c')
        c.line()
        os.kill(c.proc.pid, signal.SIGKILL)
        os.killpg(a.proc.pid, signal.SIGKILL)
        a.proc.wait()
        self.admitted(b)  # the dead holder's slot and the dead waiter's ticket no longer matter
        self.release('b')
        self.assertEqual(b.finish(), 0)
        d = self.start('--', 'true')
        self.assertEqual(d.finish(), 0)
        self.assertEqual(list((self.pool / 'queue').iterdir()), [])
        self.assertEqual(list((self.pool / 'held').iterdir()), [])
        self.assertNotIn('c start', self.order())

    def test_a_stopped_waiter_gives_up_its_place_and_says_so(self):
        a = self.holder('a')
        b = self.gated('b')
        b.line()
        os.kill(b.proc.pid, signal.SIGTERM)
        self.assertIn('stopped while waiting', b.line())
        self.assertEqual(b.finish(), 128 + signal.SIGTERM)
        self.assertEqual(list((self.pool / 'queue').iterdir()), [])
        self.release('a')
        self.assertEqual(a.finish(), 0)
        self.assertNotIn('b start', self.order())

    def test_a_stop_reaches_the_running_command_and_its_status_is_the_waiters(self):
        job = ('import signal, sys\n'
               'signal.signal(signal.SIGTERM, lambda *_: (print("got term", flush=True), sys.exit(7)))\n'
               'print("ready", flush=True)\n'
               'signal.pause()\n')
        waiter = self.start('--', sys.executable, '-c', job)
        self.assertEqual(waiter.proc.stdout.readline(), 'ready\n')
        os.kill(waiter.proc.pid, signal.SIGTERM)
        self.assertEqual(waiter.proc.stdout.readline(), 'got term\n')
        self.assertEqual(waiter.finish(), 7)

    def test_a_multi_slot_head_gives_up_with_75_and_frees_what_it_took(self):
        self.write_config('SLOTS=2\nMEMORY_GB=4\n')
        a = self.holder('a')
        every = self.start('--slots', '2', '--max-wait', '0.5', '--', 'echo', 'must not run')
        self.assertIn('gave up after', every.proc.stderr.read())
        self.assertEqual(every.proc.wait(), 75)
        self.assertEqual(every.proc.stdout.read(), '')
        self.assertEqual(list((self.pool / 'queue').iterdir()), [])
        with open(self.pool / 'slot2', 'w') as slot:
            fcntl.flock(slot, fcntl.LOCK_EX | fcntl.LOCK_NB)  # the slot it had taken is free again
        self.release('a')
        self.assertEqual(a.finish(), 0)

    def test_more_slots_than_the_pool_has_is_refused(self):
        waiter = self.start('--slots', '2', '--', 'true')
        self.assertIn('can never be met', waiter.proc.stderr.read())
        self.assertEqual(waiter.proc.wait(), 2)

    def test_the_priority_lane_goes_ahead_of_older_ordinary_waiters(self):
        a = self.holder('a')
        b = self.gated('b')
        b.line()
        c = self.gated('c', '--priority')
        c.line()
        d = self.gated('d', env={'HEAVY_SLOT_PRIORITY': '1'})
        d.line()
        self.release('a')
        a.finish()
        for name, waiter in (('c', c), ('d', d), ('b', b)):
            self.admitted(waiter)
            self.release(name)
            waiter.finish()
        self.assertEqual([line for line in self.order() if line.endswith('start')],
                         ['a start', 'c start', 'd start', 'b start'])

    def meminfo(self, free_gb):
        path = self.root / 'meminfo'
        scratch = self.root / 'meminfo.new'
        scratch.write_text(f'MemTotal: 999999999 kB\nMemAvailable: {int(free_gb * 1024 * 1024)} kB\n')
        scratch.rename(path)
        return path

    def test_memory_gate_holds_a_start_until_enough_is_free(self):
        self.write_config('SLOTS=4\nMEMORY_GB=4\nMIN_FREE_GB=10\n')
        env = {'HEAVY_MEMINFO': str(self.meminfo(5))}
        a = self.gated('a', env=env)
        self.assertIn('memory (free 5 GB', a.line())
        self.meminfo(20)
        self.admitted(a)
        # a just started and is charged its whole MEMORY_GB (4) while it grows: 12 - 4 < 10.
        self.meminfo(12)
        b = self.gated('b', env=env)
        self.assertIn('memory (free 12 GB minus recent starts 4 GB', b.line())
        self.meminfo(14)
        self.admitted(b)
        self.release('a')
        self.release('b')
        self.assertEqual((a.finish(), b.finish()), (0, 0))

    def test_a_declared_memory_charge_replaces_the_whole_slot_charge(self):
        self.write_config('SLOTS=4\nMEMORY_GB=8\nMIN_FREE_GB=10\n')
        env = {'HEAVY_MEMINFO': str(self.meminfo(20))}
        a = self.gated('a', '--memory-gb', '2', env=env)
        self.admitted(a)
        self.meminfo(12)  # 12 - 2 recent >= 10; undeclared it would have been charged 8
        b = self.gated('b', '--memory-gb', '1', env=env)
        self.admitted(b)
        self.release('a')
        self.release('b')
        self.assertEqual((a.finish(), b.finish()), (0, 0))

    def test_fsync_is_skipped_only_with_a_preload_and_unless_kept(self):
        library = self.root / 'libeatmydata.so'
        library.touch()
        self.write_config(f'SLOTS=1\nMEMORY_GB=4\nNO_FSYNC_PRELOAD={library}\n')
        show = ('--', 'sh', '-c', 'printf "%s" "$LD_PRELOAD"')
        waiter = self.start(*show)
        self.assertTrue(waiter.proc.stdout.read().startswith(str(library)))
        waiter.finish()
        waiter = self.start(*show, env={'HEAVY_SLOT_KEEP_FSYNC': '1'})
        self.assertEqual(waiter.proc.stdout.read(), '')
        waiter.finish()
        library.unlink()
        waiter = self.start(*show)
        self.assertEqual(waiter.proc.stdout.read(), '')
        waiter.finish()

    def test_a_call_inside_a_slot_is_refused(self):
        waiter = self.start('--', 'true', env={'HEAVY_SLOTS_HELD': '1', 'HEAVY_SLOT_IDS': '1'})
        self.assertIn('already inside a slot', waiter.proc.stderr.read())
        self.assertEqual(waiter.proc.wait(), 2)

    def test_bad_calls_are_refused_before_anything_queues(self):
        for args in ([], ['--'], ['--slots', '0', '--', 'true'], ['--slots', 'x', '--', 'true'],
                     ['--memory-gb', '1.5', '--', 'true'], ['--max-wait', '-1', '--', 'true'],
                     ['--nope', '--', 'true'], ['true']):
            with self.subTest(args=args):
                waiter = self.start(*args)
                waiter.proc.stderr.read()
                self.assertEqual(waiter.proc.wait(), 2)
        self.assertFalse((self.pool / 'queue').exists())


if __name__ == '__main__':
    signal.alarm(300)  # a hung fixture fails the run instead of holding it
    unittest.main(verbosity=2)
