#!/usr/bin/env python3
"""scripts/wait-for against real processes, files and pipes, with no fixed waits.

The process being waited on blocks on a FIFO until the test lets it go, and a wait the
test expects to end by itself is bounded only by the tool's own --timeout.
"""
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import unittest

WAIT_FOR = Path(__file__).resolve().with_name('wait-for')


class WaitForTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix='raring-wait-for-'))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.started = []
        self.addCleanup(self.stop_everything)

    def stop_everything(self):
        for proc in self.started:
            if proc.poll() is None:
                proc.kill()
            proc.wait()

    def job(self):
        """A process that runs until release()."""
        self.gate = self.root / 'gate.fifo'
        os.mkfifo(self.gate)
        proc = subprocess.Popen(['sh', '-c', 'read _ < "$1"', 'sh', str(self.gate)])
        self.started.append(proc)
        return proc

    def release(self, proc):
        with open(self.gate, 'w') as gate:
            gate.write('go\n')
        proc.wait()

    def wait_for(self, *args, **kwargs):
        return subprocess.Popen([str(WAIT_FOR), *map(str, args)], text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, **kwargs)

    def run_wait(self, *args):
        waiter = self.wait_for(*args)
        out, err = waiter.communicate(timeout=60)
        return waiter.returncode, out, err

    def test_a_line_that_appears_later_ends_the_wait_while_the_job_runs(self):
        proc = self.job()
        log = self.root / 'log'
        waiter = self.wait_for('--log', log, '--until', '^READY$', '--pid', proc.pid, '--timeout', 60)
        log.write_text('starting\n')
        with log.open('a') as out:
            out.write('READY\n')
        stdout, _ = waiter.communicate(timeout=60)
        self.assertEqual(waiter.returncode, 0, stdout)
        self.assertIn("matched 'READY'", stdout)
        self.assertIsNone(proc.poll())
        self.release(proc)

    def test_the_log_may_hold_the_line_from_before_the_wait_began(self):
        log = self.root / 'log'
        log.write_text('early READY\n')
        status, out, _ = self.run_wait('--log', log, '--until', 'READY', '--timeout', 60)
        self.assertEqual(status, 0, out)

    def test_every_pid_exiting_without_a_match_is_status_1(self):
        proc = self.job()
        log = self.root / 'log'
        log.write_text('nothing here\n')
        waiter = self.wait_for('--log', log, '--until', 'READY', '--pid', proc.pid, '--timeout', 60)
        self.release(proc)
        stdout, _ = waiter.communicate(timeout=60)
        self.assertEqual(waiter.returncode, 1, stdout)

    def test_a_line_written_as_the_job_exits_still_counts(self):
        log = self.root / 'log'
        proc = subprocess.Popen(['sh', '-c', 'echo READY > "$1"', 'sh', str(log)])
        self.started.append(proc)
        proc.wait()
        status, out, _ = self.run_wait('--log', log, '--until', '^READY$', '--pid', proc.pid, '--timeout', 60)
        self.assertEqual(status, 0, out)

    def test_pids_alone_wait_for_all_of_them(self):
        first, second = self.job(), subprocess.Popen(['true'])
        self.started.append(second)
        second.wait()
        waiter = self.wait_for(first.pid, second.pid, '--timeout', 60)
        self.assertIsNone(waiter.poll())
        self.release(first)
        stdout, _ = waiter.communicate(timeout=60)
        self.assertEqual(waiter.returncode, 0, stdout)

    def test_a_job_that_is_still_running_when_the_timeout_passes_is_124(self):
        proc = self.job()
        status, out, _ = self.run_wait(proc.pid, '--timeout', 0.3)
        self.assertEqual(status, 124, out)
        self.assertIn('timed out', out)
        self.release(proc)

    def test_a_pipe_from_a_process_substitution_is_followed(self):
        proc = self.job()
        read_end, write_end = os.pipe()
        waiter = self.wait_for('--log', f'/proc/self/fd/{read_end}', '--until', 'READY|FAIL',
                               '--pid', proc.pid, '--timeout', 60, pass_fds=(read_end,))
        os.close(read_end)
        os.write(write_end, b'quiet\r\nREADY\r\n')
        stdout, _ = waiter.communicate(timeout=60)
        os.close(write_end)
        self.assertEqual(waiter.returncode, 0, stdout)
        self.release(proc)

    def test_a_closed_pipe_is_not_read_again_and_the_job_still_ends_the_wait(self):
        proc = self.job()
        read_end, write_end = os.pipe()
        waiter = self.wait_for('--log', f'/proc/self/fd/{read_end}', '--until', 'READY',
                               '--pid', proc.pid, '--timeout', 60, pass_fds=(read_end,))
        os.close(read_end)
        os.write(write_end, b'no marker\n')
        os.close(write_end)
        self.release(proc)
        stdout, _ = waiter.communicate(timeout=60)
        self.assertEqual(waiter.returncode, 1, stdout)

    def test_calls_it_cannot_make_sense_of_are_refused(self):
        for args in ([], ['--until', 'x'], ['--log', str(self.root / 'log')], ['--pid', '0'],
                     ['--pid', 'x'], ['--log', str(self.root / 'log'), '--until', '('],
                     ['1', '--timeout', '0']):
            with self.subTest(args=args):
                status, _, err = self.run_wait(*args)
                self.assertEqual(status, 2, err)


if __name__ == '__main__':
    signal.alarm(300)  # a hung fixture fails the run instead of holding it
    unittest.main(verbosity=2)
