#!/usr/bin/env python3
"""Host-side checks of the Personal suite's case selection and spare-memory floor: no simulator needed."""
import contextlib
import importlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
app = importlib.import_module('watch-personal-app')
sleep = importlib.import_module('watch-sleep-check')


class Runner:
    @staticmethod
    def require(condition, message):
        if not condition:
            raise ValueError(message)


def results(case, spare, *, resident=1000, ballast=768, stop='-403'):
    """What a measured case and its unprobed twin report when every measured reply has `spare` bytes to spare."""
    common = {'reply_kinds': ['sleep', 'hrv'], 'sdk_reply_codes': [200, 200], 'body_bytes': [4111, 327]}
    labels = [turn.label for turn in app.CLOSED[case] if turn.measure]
    return ({label: {**common, 'probes': [[ballast, 50_000 + spare, stop]] * 2,
                     'reply_used_bytes': [50_000 + resident] * 2} for label in labels},
            {label: {**common, 'reply_used_bytes': [50_000] * 2} for label in labels})


class SpareFloor(unittest.TestCase):
    CASE = 'closed-structured-spare'

    def settle(self, spare, **options):
        measured, twin = results(self.CASE, spare, **options)
        app.settle_spare(Runner, self.CASE, self.CASE, measured, twin)
        return measured['representative']

    def test_the_floor_itself_passes(self):
        self.assertEqual(app.SPARE_FLOOR, 1024)
        self.assertEqual(self.settle(1024)['minimum_spare_bytes'], 1024)

    def test_one_step_under_the_floor_fails(self):
        self.assertLessEqual(app.FIXTURE.SPARE_STEP, 8)
        with self.assertRaisesRegex(ValueError, 'less than 1024 B spare'):
            self.settle(1024 - app.FIXTURE.SPARE_STEP)

    def test_the_probers_own_memory_is_measured_and_not_added(self):
        for resident in (0, 888, 1008, 4096):
            with self.assertRaisesRegex(ValueError, 'less than 1024 B spare'):
                self.settle(1016, resident=resident)
            self.assertEqual(self.settle(1032, resident=resident)['prober_resident_bytes'], [resident] * 2)

    def test_a_reply_refused_with_an_empty_ballast_has_nothing_to_spare(self):
        with self.assertRaisesRegex(ValueError, app.UNMEASURABLE):
            self.settle(1500, ballast=-1)
        self.assertEqual(self.settle(1500, ballast=0)['minimum_spare_bytes'], 1500)

    def test_a_probe_still_delivered_at_the_last_size_is_a_lower_bound(self):
        self.assertEqual(self.settle(3000, stop='last')['spare_is_a_lower_bound'], [True, True])
        self.assertEqual(self.settle(1200)['spare_is_a_lower_bound'], [False, False])

    def test_a_probe_refused_for_another_reason_is_not_a_measurement(self):
        with self.assertRaisesRegex(ValueError, 'other than memory'):
            self.settle(1200, stop='500')

    def test_replies_that_differ_from_the_unprobed_twin_fail(self):
        measured, twin = results(self.CASE, 1200)
        twin['representative']['body_bytes'] = [4111, 328]
        with self.assertRaisesRegex(ValueError, 'did not see the same replies'):
            app.settle_spare(Runner, self.CASE, self.CASE, measured, twin)


class Controls(unittest.TestCase):
    def check(self, probed, limit):
        """The controls of one case whose unprobed service runs out above `limit` bytes held."""
        case = 'closed-recheck'
        label = 'resume'
        summaries = {f'{case}-light': {label: {}},
                     f'{case}-feed-spare-light': {label: {'minimum_spare_bytes': probed, 'reply_spare_bytes': [probed],
                                                          'spare_is_a_lower_bound': [False]}}}
        tried = []

        def held(runner, root, config, case_, plain, bytes_):
            tried.append(bytes_)
            return [bytes_] if bytes_ <= limit else None

        with mock.patch.object(app, 'suite', return_value=dict(summaries)), \
                mock.patch.object(app, 'held_control', side_effect=held):
            measured = app.controls(Runner, Path('/nonexistent'), cases=(case,))
        self.assertTrue(all(bytes_ % 8 == 0 and bytes_ > 0 for bytes_ in tried))
        failed = [name for name, value in measured.items() if value == {'passed': False}]
        return measured['controls'].get(case), failed

    def test_the_held_bytes_are_bracketed_to_one_step(self):
        for probed, limit in ((1200, 1200), (1200, 1112), (1200, 2400), (1400, 40)):
            summary, _ = self.check(probed, limit)
            self.assertEqual((summary['held_and_delivered'], summary['held_and_refused']),
                             (limit // 8 * 8, limit // 8 * 8 + 8), (probed, limit))

    def test_a_probed_figure_has_to_be_what_direct_delivery_holds(self):
        for limit, failures in ((1200, 0), (1208, 1), (1192, 1), (1248, 1), (1016, 1)):
            self.assertEqual(len(self.check(1200, limit)[1]), failures, limit)
        # One step over the floor on the probe and under it directly.
        self.assertEqual(len(self.check(1024, 1016)[1]), 1)

    def test_a_control_that_never_runs_out_is_not_a_pass(self):
        summary, failed = self.check(1200, 1_000_000)
        self.assertIsNone(summary)
        self.assertEqual(len(failed), 1)

    def test_only_running_out_of_memory_counts_as_a_refusal(self):
        for message, refused in (('resume: scheduled morning result never arrived (finish -403, 1 B)', True),
                                 ('resume: scheduled morning result never arrived (finish -402, 1 B)', True),
                                 ('resume: Out Of Memory Error', True),
                                 ('resume: foreground: symbol not found', False),
                                 ('resume: scheduled morning result never arrived (finish -400, 1 B)', False)):
            with mock.patch.object(app, 'run_stored_case', side_effect=ValueError(message)), \
                    mock.patch.object(app, 'scan_evidence'), mock.patch.dict(app.CLOSED):
                arguments = (Runner, Path('/nonexistent'), None, 'closed-recheck', {}, 1024)
                if refused:
                    self.assertIsNone(app.held_control(*arguments))
                else:
                    with self.assertRaises(ValueError):
                        app.held_control(*arguments)

    def floor(self, message, delivers):
        """A spare case the prober can't measure, with a held control that delivers or doesn't."""
        def run(runner, root, config, case, theme, twin):
            if case.endswith('-spare'):
                raise ValueError(message)
            return {'representative': {'requests': 6}}

        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                mock.patch.object(app, 'run_case', side_effect=run), mock.patch.object(app, 'scan_evidence'), \
                mock.patch.object(app, 'held_control', return_value=[delivers] if delivers else None) as held:
            (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
            outcome = app.suite(Runner, Path(home), ('closed-structured',))
        return outcome['closed-structured-spare-light'], [call.args[-1] for call in held.call_args_list]

    def test_the_floor_is_checked_by_holding_it_when_the_prober_cannot_measure(self):
        for message in (app.UNMEASURABLE, 'resume: scheduled morning result never arrived (finish -403, 1 B)'):
            result, held = self.floor(message, 1024)
            self.assertEqual((result['representative']['minimum_spare_bytes'], held), (1024, [1000]))
            # Ran out of memory, or delivered while really holding less than the floor.
            for delivers in (None, 1016):
                self.assertEqual(self.floor(message, delivers), ({'passed': False}, [1000]))
        self.assertEqual(self.floor('resume: foreground: symbol not found', 1024), ({'passed': False}, []))

    def test_a_probed_case_passes_only_if_the_floor_is_also_delivered_directly(self):
        def run(runner, root, config, case, theme, twin):
            return {'representative': {'requests': 6, 'minimum_spare_bytes': 1296}}

        for delivers, passed in ((1024, True), (1016, False), (None, False)):
            with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                    mock.patch.object(app, 'run_case', side_effect=run), mock.patch.object(app, 'scan_evidence'), \
                    mock.patch.object(app, 'held_control', return_value=delivers and [delivers]) as held:
                (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
                outcome = app.suite(Runner, Path(home), ('closed-structured',))
            self.assertEqual(outcome['closed-structured-spare-light'] != {'passed': False}, passed, delivers)
            self.assertEqual(held.call_count, 1)

    def test_each_probed_baseline_is_held_once_and_on_its_own_heart_rate_source(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                mock.patch.object(app, 'run_case', side_effect=lambda runner, root, config, case, theme, twin: {'case': case}), \
                mock.patch.object(app, 'floor_control', return_value=True) as floor:
            (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
            app.suite(Runner, Path(home), ('closed-faults', 'closed-recheck'))
        self.assertEqual([(call.args[3], call.args[4]['case']) for call in floor.call_args_list],
                         [('closed-faults', 'closed-faults'), ('closed-recheck', 'closed-recheck')])

    def test_a_control_holds_only_in_its_measured_turn(self):
        with mock.patch.dict(app.CLOSED):
            app.hold_case('closed-recheck_hold1024')
            turns = app.run_turns('closed-recheck_hold1024')
            self.assertEqual([turn.label for turn in turns], ['morning', 'resume'])
            self.assertEqual([row[4] for row in app.turn_settings('closed-recheck_hold1024')], [0, 1024, 0])
            self.assertEqual(app.scenario('closed-recheck_hold1024'), 'closed-recheck')
            for name in ('closed-recheck_hold4', 'closed-recheck_hold0', 'nothing_hold8'):
                with self.assertRaises(ValueError):
                    app.hold_case(name)


class Selection(unittest.TestCase):
    def test_each_saved_lead_gets_a_fed_baseline_and_measurement(self):
        for name, lead in (('off', 0), ('30', 30), ('60', 60), ('90', 90)):
            case = f'closed-faults-{name}'
            twin = case + '-feed-spare'
            self.assertIn(case, app.MEMORY_CASES)
            self.assertEqual(app.STORED_LEADS[case], lead)
            self.assertEqual(app.expand((case,)), [case, twin])
            self.assertTrue(app.fed(case) and app.fed(twin))
            self.assertEqual(app.CLOSED[case], app.CLOSED['closed-faults'])

    def test_each_sequence_is_measured_with_every_saved_lead(self):
        self.assertEqual(set(app.SEQUENCE_NAMES), set(app.SEQUENCES))
        for base in app.SEQUENCE_NAMES:
            for suffix, lead in (('', -1), ('-off', 0), ('-30', 30), ('-60', 60), ('-90', 90)):
                case = base + suffix
                self.assertIn(case, app.MEMORY_LEAD_CASES)
                self.assertEqual(case in app.MEMORY_CASES, lead <= 0)
                self.assertEqual((app.scenario(case), app.stored_lead(case)), (base, lead))
                self.assertEqual(app.expand((case,)), [case, f'{case}-feed-spare'])
                self.assertEqual([turn.label for turn in app.CLOSED[case] if turn.measure], ['resume'])
        self.assertLessEqual(set(app.CONTROL_CASES), set(app.MEMORY_CASES))

    def test_the_layout_sweep_repeats_every_lead_at_every_size(self):
        self.assertLessEqual({0, 104, 1024}, set(app.LAYOUT_EXTRA))
        self.assertLess(max(b - a for a, b in zip(app.LAYOUT_EXTRA, app.LAYOUT_EXTRA[1:])), 512)
        # Saved Off, no saved choice and each saved lead, for the late sync and then the resume.
        bases = ('closed-sleep-trial', 'closed-reminder', 'closed-reminder-30', 'closed-reminder-60', 'closed-reminder-90',
                 'closed-faults', 'closed-faults-off', 'closed-faults-30', 'closed-faults-60', 'closed-faults-90',
                 *app.SEQUENCE_LEADS)
        self.assertEqual(set(app.LAYOUT), {f'{base}_{extra}' for base in bases for extra in app.LAYOUT_EXTRA})
        for case in app.LAYOUT:
            self.assertIn(case, app.MEMORY_LEAD_CASES)
            self.assertEqual(app.expand((case,)), [case])
            faults = app.scenario(case) == 'closed-faults' or app.scenario(case) in app.SEQUENCE_NAMES
            self.assertEqual(app.fed(case), faults)
            turns = app.run_turns(case)
            self.assertEqual(turns[-1].label, 'resume' if faults else 'late-night-sync')
            self.assertEqual(turns, app.CLOSED[case][:len(turns)])

    def test_the_standing_gate_sweeps_no_saved_choice_and_off(self):
        swept = {app.LAYOUT[case][0] for case in app.MEMORY_CASES if case in app.LAYOUT}
        self.assertEqual(swept, {'closed-reminder', 'closed-sleep-trial', 'closed-faults', 'closed-faults-off',
                                 *(f'{name}{suffix}' for name in app.SEQUENCE_NAMES for suffix in ('', '-off'))})
        self.assertEqual(sum(case in app.LAYOUT for case in app.MEMORY_CASES), len(swept) * len(app.LAYOUT_EXTRA))
        self.assertEqual(set(app.MEMORY_LEAD_CASES), set(app.MEMORY_CASES) | set(app.LAYOUT) | set(app.SEQUENCE_LEADS))
        self.assertEqual(len(app.MEMORY_LEAD_CASES), len(set(app.MEMORY_LEAD_CASES)))

    def test_a_case_the_simulator_failed_to_hold_or_start_runs_once_more(self):
        lost = ValueError(f'backed-off: {app.STORE_LOST}')
        unstarted = ValueError(f'resume: Personal simulator check: {app.NO_TRANSPORT}')
        missing = ValueError('resume: foreground: simulator reported an error: Symbol Not Found Error')
        with tempfile.TemporaryDirectory() as home, mock.patch.object(app, 'scan_evidence'):
            for failures, calls in (([lost, {'passed': True}], 2), ([lost, lost], 2), ([unstarted, {'passed': True}], 2),
                                    ([unstarted, unstarted], 2), ([missing], 1), ([ValueError('-403')], 1)):
                with mock.patch.object(app, 'run_case', side_effect=failures) as run:
                    if isinstance(failures[-1], ValueError):
                        with self.assertRaises(ValueError):
                            app.run_stored_case(Runner, Path(home), None, 'closed-faults', 'light', None)
                    else:
                        self.assertEqual(app.run_stored_case(Runner, Path(home), None, 'closed-faults', 'light', None),
                                         {'passed': True})
                    self.assertEqual(run.call_count, calls)

    def test_a_second_run_is_named_in_the_results(self):
        lost = ValueError(f'resume: {app.STORE_LOST}')
        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                mock.patch.object(app, 'run_case', side_effect=[lost, {}, {}]), mock.patch.object(app, 'scan_evidence'), \
                mock.patch.object(app, 'expand', lambda cases: ['closed-reminder', 'closed-empty-ring']):
            (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
            outcome = app.suite(Runner, Path(home), ())
        self.assertEqual(outcome['retried_after_a_simulator_fault'], ['closed-reminder-light'])

    def test_structured_sleep_reply_has_the_bedtime_fields(self):
        for index in (app.FIXTURE.WATCH_DAYS - 2, app.FIXTURE.WATCH_DAYS - 1):
            payload = app.FIXTURE.watch_payload('sleep', index, index, structured=True)
            self.assertEqual(len(json.dumps(payload, separators=(',', ':')).encode()), 4111)
            row = payload[0]
            self.assertIs(row['sleepWindowConfirmed'], True)
            need = row['nextSleepNeed']
            self.assertEqual(need['calendarDate'], str(app.FIXTURE.watch_day(index) + app.FIXTURE.DAY))
            self.assertEqual((need['recommendedBedtimeStartMins'], need['recommendedBedtimeEndMins']), (1320, 1360))

    def test_a_spare_case_alone_is_refused(self):
        with self.assertRaisesRegex(ValueError, 'baseline closed-structured is not selected'):
            app.expand(('closed-structured-spare',))

    def test_a_spare_case_with_its_baseline_runs_once_after_it(self):
        names = app.expand(('closed-structured', 'closed-structured-spare'))
        self.assertEqual(names, ['closed-structured', 'closed-structured-spare'])

    def test_a_baseline_brings_its_twins(self):
        self.assertEqual(app.expand(('closed-faults',)),
                         ['closed-faults', 'closed-faults-nofeed', 'closed-faults-spare', 'closed-faults-feed-spare'])

    def test_a_spare_case_listed_before_its_baseline_still_runs_after_it(self):
        self.assertEqual(app.expand(('closed-structured-spare', 'closed-structured')), ['closed-structured', 'closed-structured-spare'])
        self.assertEqual(app.expand(('closed-faults-feed-spare', 'closed-faults')),
                         ['closed-faults', 'closed-faults-nofeed', 'closed-faults-spare', 'closed-faults-feed-spare'])

    def test_spare_cases_keep_their_baselines_heart_rate_source(self):
        def run(runner, root, config, case, theme, twin):
            if case.endswith('-spare'):
                self.assertEqual(twin['fed'], app.fed(case))
                self.assertEqual(app.fed(case), case.endswith('-feed-spare'))
            return {'fed': app.fed(case)}

        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                mock.patch.object(app, 'run_case', side_effect=run), mock.patch.object(app, 'floor_control', return_value=True):
            (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
            outcome = app.suite(Runner, Path(home), ('closed-faults',))
        self.assertTrue(outcome['closed-faults-feed-spare-light']['fed'])
        self.assertFalse(outcome['closed-faults-spare-light']['fed'])

    def test_a_spare_case_whose_baseline_has_no_result_fails_instead_of_being_skipped(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.dict(os.environ, {'HOME': home}), \
                mock.patch.object(app, 'expand', lambda cases: ['closed-structured-spare']), \
                mock.patch.object(app, 'run_case', side_effect=AssertionError('measured without a baseline')):
            (Path(home) / '.Garmin/ConnectIQ').mkdir(parents=True)
            (Path(home) / '.Garmin/ConnectIQ/simulator.ini').write_text('UseHttpsRequirements=0\n')
            outcome = app.suite(Runner, Path(home), ('closed-structured-spare',))
        self.assertEqual(outcome['closed-structured-spare-light'], {'passed': False})


class EveningWalk(unittest.TestCase):
    def test_uses_the_in_window_pass_not_the_first_entry(self):
        due = int(sleep.BED.timestamp()) - 3600
        log = (f'SERVICE entry at={due - 60} used=41000\nSLEEP idle\n'
               f'SERVICE entry at={due + 240} used=41000\nSLEEP evening slot at={due + 240}\n')
        sleep.verify('evening', log, [], [])
        with self.assertRaisesRegex(ValueError, 'missing line'):
            sleep.verify('evening', log.splitlines()[0] + '\nSLEEP idle\n', [], [])


DEBUG = ('<annotationEntry annotation="background" class="Collect" module="globals" symbol="run"/>'
         '<annotationEntry annotation="background" class="RaringApp" module="globals" symbol="wasInstalled"/>'
         '<annotationEntry annotation="glance" class="Snap" module="globals" symbol="glance"/>'
         '<functionEntry accessMode="public" endPc="109" name="run" parent="Collect" startPc="100"/>'
         '<functionEntry accessMode="public" endPc="209" name="wasInstalled" parent="RaringApp" startPc="200"/>'
         '<functionEntry accessMode="public" endPc="309" name="glance" parent="Snap" startPc="300"/>')


class ImageParity(unittest.TestCase):
    shipped = ({'code': 100, 'data': 50, 'total': 150},
               {'Collect.run': 10, 'RaringApp.onAppInstall': 12, 'RaringApp.onAppUpdate': 5, 'Source.vo2': 51,
                'RaringApp.getGlanceView': 28, 'RaringService.onTemporalEvent': 80})
    built = {'code': 130, 'data': 90, 'total': 220}

    def case(self, image=built, **changes):
        functions = {'Collect.run': 10, 'RaringApp.wasInstalled': 12, 'RaringApp.wasUpdated': 5, 'Source.vo2': 12,
                     'RaringService.onTemporalEvent': 104, 'Probe.begin': 40}
        functions.update(changes)
        return image, {name: size for name, size in functions.items() if size is not None}

    def test_only_background_functions_count(self):
        self.assertEqual(app.background_functions(DEBUG), {'Collect.run': 10, 'RaringApp.wasInstalled': 10})

    def test_the_compiler_report_gives_the_sections(self):
        report = '  Background:\n    Code: 7 bytes\n    Data: 8 bytes\n    Total: 15 bytes (1.0% of 65536 available)\n'
        self.assertEqual(app.image_sizes(report), {'code': 7, 'data': 8, 'total': 15})

    def test_a_larger_image_with_the_named_substitutions_passes(self):
        parity = app.image_parity(self.shipped, self.case())
        self.assertTrue(parity['renamed_handlers_equal'])
        self.assertEqual(parity['replaced_functions'], {'Source.vo2': [51, 12]})
        self.assertEqual(parity['left_out_functions'], {'RaringApp.getGlanceView': 28})
        self.assertEqual(parity['larger_functions'], {'RaringService.onTemporalEvent': [80, 104]})
        self.assertEqual(parity['test_only_function_bytes'], 40)

    def test_an_image_equal_to_the_shipped_one_passes(self):
        app.image_parity(self.shipped, self.case(self.shipped[0], **{'RaringService.onTemporalEvent': 80}))

    def test_a_missing_section_report_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity(self.shipped, self.case(None))

    def test_an_incomplete_section_report_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity(self.shipped, self.case({'code': 130, 'data': 90}))

    def test_a_missing_shipped_report_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity((None, self.shipped[1]), self.case())

    def test_a_missing_function_table_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity(self.shipped, (self.built, None))

    def test_a_smaller_code_section_fails(self):
        with self.assertRaisesRegex(ValueError, r'smaller than the shipped one.*code'):
            app.image_parity(self.shipped, self.case({'code': 99, 'data': 90, 'total': 189}))

    def test_a_smaller_data_section_fails(self):
        with self.assertRaisesRegex(ValueError, r'smaller than the shipped one.*data'):
            app.image_parity(self.shipped, self.case({'code': 130, 'data': 49, 'total': 179}))

    def test_a_smaller_on_temporal_event_fails(self):
        with self.assertRaisesRegex(ValueError, 'RaringService.onTemporalEvent'):
            app.image_parity(self.shipped, self.case(**{'RaringService.onTemporalEvent': 79}))

    def test_a_missing_function_fails(self):
        with self.assertRaisesRegex(ValueError, 'differs from the shipped one in .*Collect.run'):
            app.image_parity(self.shipped, self.case(**{'Collect.run': None}))

    def test_a_smaller_function_fails(self):
        with self.assertRaisesRegex(ValueError, 'differs from the shipped one in .*Collect.run'):
            app.image_parity(self.shipped, self.case(**{'Collect.run': 9}))

    def test_the_replaced_function_has_to_be_there(self):
        with self.assertRaisesRegex(ValueError, 'Source.vo2'):
            app.image_parity(self.shipped, self.case(**{'Source.vo2': None}))

    def test_a_total_that_is_not_code_plus_data_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity(({'code': 32045, 'data': 8828, 'total': 40873}, self.shipped[1]),
                             self.case({'code': 33178, 'data': 9676, 'total': 40278}))

    def test_a_consistent_total_that_is_smaller_than_shipped_fails(self):
        with self.assertRaisesRegex(ValueError, 'smaller than the shipped one'):
            app.image_parity(self.shipped, self.case({'code': 90, 'data': 40, 'total': 130}))

    def test_an_inconsistent_shipped_total_fails(self):
        with self.assertRaisesRegex(ValueError, 'no valid size report'):
            app.image_parity(({'code': 100, 'data': 50, 'total': 149}, self.shipped[1]), self.case())

    def test_an_unrenamed_install_handler_next_to_its_renamed_twin_fails(self):
        with self.assertRaisesRegex(ValueError, 'RaringApp.onAppInstall'):
            app.image_parity(self.shipped, self.case(**{'RaringApp.onAppInstall': 12}))

    def test_an_unrenamed_install_handler_instead_of_the_renamed_one_fails(self):
        with self.assertRaisesRegex(ValueError, 'RaringApp.onAppUpdate'):
            app.image_parity(self.shipped, self.case(**{'RaringApp.wasUpdated': None, 'RaringApp.onAppUpdate': 5}))

    def test_a_renamed_handler_of_another_size_fails_beside_an_equal_unrenamed_one(self):
        with self.assertRaisesRegex(ValueError, 'RaringApp.onAppInstall'):
            app.image_parity(self.shipped, self.case(**{'RaringApp.wasInstalled': 1, 'RaringApp.onAppInstall': 12}))

    def test_a_missing_renamed_handler_fails(self):
        with self.assertRaisesRegex(ValueError, 'RaringApp.onAppUpdate'):
            app.image_parity(self.shipped, self.case(**{'RaringApp.wasUpdated': None}))

    def test_a_renamed_handler_that_changed_size_fails(self):
        with self.assertRaisesRegex(ValueError, 'RaringApp.onAppInstall'):
            app.image_parity(self.shipped, self.case(**{'RaringApp.wasInstalled': 13}))


class FreeObservations(unittest.TestCase):
    log = ('SERVICE reply token 200 53584\nNET personal symbol (191) status=200 ms=11 free=7640\n'
           'SERVICE reply hrv 200 56400\nNET personal symbol (274) status=200 ms=6 free=4832\n')

    def test_one_per_delivered_reply_in_callback_order(self):
        self.assertEqual(app.free_observations(Runner, 'turn', self.log, [200, 200], True), [7640, 4832])

    def test_a_missing_observation_fails_a_measured_turn(self):
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', self.log.split('SERVICE reply hrv')[0], [200, 200], True)

    def test_no_observation_at_all_fails_a_measured_turn(self):
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', 'SERVICE reply token 200 1\n', [200], True)

    def test_an_extra_or_reordered_observation_fails_a_measured_turn(self):
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', self.log, [200], True)
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', self.log.replace('status=200 ms=6', 'status=429 ms=6'), [200, 200], True)

    def test_two_observations_after_the_first_reply_and_none_after_the_second_fail(self):
        log = ('SERVICE reply token 200 1\nNET personal symbol (1) status=200 ms=1 free=7000\n'
               'NET personal symbol (2) status=200 ms=1 free=6000\nSERVICE reply hrv 200 2\nSERVICE finish 5 200 2 9 3\n')
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', log, [200, 200], True)

    def test_an_observation_before_the_first_reply_fails(self):
        with self.assertRaisesRegex(ValueError, 'exactly one matching free= observation'):
            app.free_observations(Runner, 'turn', 'NET personal symbol (1) status=200 ms=1 free=9\n' + self.log, [200, 200], True)

    def test_each_reply_is_paired_when_the_service_finishes_after_the_last(self):
        self.assertEqual(app.free_observations(Runner, 'turn', self.log + 'SERVICE finish 5 200 2 9 3\n', [200, 200], True),
                         [7640, 4832])

    def test_an_extra_observation_after_the_finish_fails_and_is_not_returned(self):
        log = self.log + 'SERVICE finish 5 200 2 9 3\nNET personal symbol (274) status=200 ms=1 free=4832\n'
        with self.assertRaisesRegex(ValueError, 'after the finish'):
            app.free_observations(Runner, 'turn', log, [200, 200], True)

    def test_an_unmeasured_turn_may_have_none(self):
        self.assertEqual(app.free_observations(Runner, 'turn', '', [], False), [])


class PrivateConsumer(unittest.TestCase):
    def consume(self, summary):
        """Runs the consumer after an earlier launch left a file on the suite's watch; returns each launch's watch."""
        class Consumer(Runner):
            DEVICE = 'invented'
            FAILURE = r'Error:'

        watches = []

        def see(env):
            watch = Path((env or os.environ)['TMPDIR'])
            watches.append((watch, sorted(path.name for path in watch.iterdir())))

        @contextlib.contextmanager
        def simulator(command, env=None, **_):
            see(env)
            yield

        def monkeydo(command, env=None, stdout=None, **_):
            see(env)
            stdout.write(f'Executing test faceUsesPrivateAppPublication...\n{summary}\n'.encode())
            return mock.Mock(returncode=0)

        with tempfile.TemporaryDirectory() as scratch, tempfile.TemporaryDirectory() as shared, \
                mock.patch.dict(os.environ, {'TMPDIR': shared}), \
                mock.patch.object(app, 'consumer_scratch'), mock.patch.object(app, 'exclude'), \
                mock.patch.object(app, 'package_parts', return_value=[b'']), mock.patch.object(app, 'scan_evidence'), \
                mock.patch.object(app.key_check, 'checked'), mock.patch.object(app.key_check, 'contains', return_value=True), \
                mock.patch.object(app.key_check, 'process', simulator), \
                mock.patch.object(app.key_check, 'wait_for_listener'), mock.patch.object(app.subprocess, 'run', monkeydo):
            Path(shared, 'installed-app').touch()
            app.consumer_tests(Consumer, Path(scratch), str(Path(scratch, 'tests.prg')))
            return Path(scratch), watches

    def test_the_face_runs_on_a_watch_the_earlier_launches_never_touched(self):
        scratch, watches = self.consume('PASSED (passed=1, failed=0, errors=0)')
        self.assertEqual(watches, [(scratch / 'watch', [])] * 2)

    def test_a_face_error_still_fails(self):
        with self.assertRaisesRegex(ValueError, 'did not pass'):
            self.consume('Error: Unhandled Exception\nFAILED (passed=0, failed=0, errors=1)')


if __name__ == '__main__':
    unittest.main()
