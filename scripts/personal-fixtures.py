"""Invented Personal API replies and independent Raring assertions.

Dates are inclusive. For history, use one fixed origin across slices so an
observation does not change when requested in a differently sized batch.
"""
import json
import math
from datetime import date, timedelta
from fractions import Fraction

SAMPLE_DAY = date(2024, 3, 1)
TOKEN = 'synthetic.payload.signature'
DAY = timedelta(days=1)


def dates(first, last):
    for offset in range((last - first).days + 1):
        yield first + offset * DAY


def sleep_summary(day, origin):
    n = (day - origin).days % 7
    wake = local_wake_ms(day, 24447 + n * 60)
    return {
        'calendarDate': day.isoformat(),
        'sleepTimeSeconds': 25290 + 60 * n,
        'awakeSleepSeconds': 0 if n == 0 else 60 * n + 30,
        # Garmin sends local epoch milliseconds; the fixture's watch is at UTC.
        'sleepEndTimestampLocal': wake,
        'sleepStartTimestampGMT': wake - (25290 + 60 * n + (60 * n + 30 if n else 0)) * 1000,
        'sleepEndTimestampGMT': wake,
        'sleepScores': {
            'overall': {'value': 83 - n, 'qualifierKey': 'GOOD'},
            'duration': {'value': 88, 'qualifierKey': 'GOOD'},
        },
        'sleepNeed': {'actual': 461 + n, 'baseline': 431 + n, 'calendarDate': str(day)},
        'nextSleepNeed': {'actual': 482 + n, 'baseline': 433 + n},
        'deepSleepSeconds': 5100, 'lightSleepSeconds': 13800, 'remSleepSeconds': 6390,
    }


def hrv(day, origin):
    n = (day - origin).days % 7
    return {'calendarDate': str(day), 'lastNightAvg': 57 + n, 'weeklyAvg': 58,
            'lastNight5MinHigh': 78, 'status': 'BALANCED',
            'baseline': {'balancedLow': 50, 'balancedUpper': 66, 'lowUpper': 43}}


def fitness_age(day, origin):
    # The live shape: one object, dated by a local timestamp with a fraction and no zone.
    n = (day - origin).days % 7
    return {'chronologicalAge': 47, 'fitnessAge': 41.45 - n / 10, 'achievableFitnessAge': 38.2,
            'previousFitnessAge': 41.9,
            'components': {'bodyFat': {'value': 21.5, 'targetValue': 18.0, 'improvementValue': 3.5,
                                       'potentialAge': 39.1, 'priority': 2, 'stale': False,
                                       'lastMeasurementDate': '2026-01-04'},
                           'vigorousDaysAvg': {'value': 2.3, 'targetValue': 3, 'potentialAge': 40.2, 'priority': 1,
                                               'stale': False, 'numOfWeeksForIm': 4},
                           'rhr': {'value': 52, 'stale': False},
                           'vigorousMinutesAvg': {'value': 61.5, 'targetValue': 75, 'potentialAge': 40.8,
                                                  'priority': 3, 'stale': False, 'numOfWeeksForIm': 4}},
            'lastUpdated': f'{day}T08:14:31.0'}


def maxmet(day, origin):
    n = (day - origin).days % 7
    return {'generic': {'calendarDate': str(day), 'vo2MaxValue': 48.5 + n, 'vo2MaxPreciseValue': 48.52 + n},
            'cycling': {'calendarDate': str(day), 'vo2MaxValue': 56, 'vo2MaxPreciseValue': 55.8}}


def sleep_range(first, last, origin):
    return [sleep_summary(day, origin) for day in dates(first, last)]


def hrv_range(first, last, origin):
    return {'hrvSummaries': [hrv(day, origin) for day in dates(first, last)]}


def maxmet_range(first, last, origin):
    return [maxmet(day, origin) for day in dates(first, last)]


def responses(day, origin):
    return {'token': TOKEN, 'sleep': sleep_range(day, day, origin),
            'hrv': hrv_range(day, day, origin),
            'age': fitness_age(day, origin), 'vo2': maxmet_range(day - 6 * DAY, day, origin)}


def expected(day, origin):
    n = (day - origin).days % 7
    return {'hv': 57 + n, 'sl': 422 + n, 'nd': 461 + n, 'ss': 83 - n,
            'nb': 431 + n, 'nx': 482 + n, 'be': 24447 + n * 60, 'ab': (n + 1) if n else 0,
            'age': 415 - n, 'vo': 49 + n}


SAMPLE_REFERENCES = {'hv': '57', 'ss': '83', 'sl': '422', 'nd': '461',
                     'nb': '431', 'nx': '482', 'ab': '0', 'be': '06:47',
                     'age': '2024-03-01 42', 'vo': '2024-02-24 2024-03-01 2024-03-01 49'}


WATCH_TODAY = date(2026, 12, 16)
WATCH_DAYS = 60
WATCH_ORIGIN = WATCH_TODAY - (WATCH_DAYS - 1) * DAY
EPOCH = date(1970, 1, 1)
API_KEY = 'synthetic-personal-key'
RENEWAL_KEY = 'synthetic-personal-renewal-key'
WATCH_TOKEN = 'synthetic.' + 'b' * 1162 + '.signature'
WATCH_FIELDS = ('rh', 'hv', 'sl', 'nd', 'ss', 'nb', 'nx', 'be', 'ab', 'ws', 'we')
RECOMMENDATION_SLOT = 24
MORNING_MODES = ('morning', 'morning-recommendation')
MORNING_BODY_MIN = (1182, 3211, 327, 3179, 327, 1792)
STRUCTURED_MORNING_BODY_MIN = (1182, 4111, 327, 4111, 327, 1792)


def watch_day(index, *, origin=WATCH_ORIGIN):
    return origin + index * DAY


def watch_expected(index, mismatch=False, recommendation=False):
    if index == 17:
        return {}
    ordinary = expected(watch_day(index), WATCH_ORIGIN)
    absent = {19: ('hv',), 23: ('ss', 'nx'), 25: ('be',)}
    omitted = (('sl', 'nd', 'ss', 'be', 'ab') if index == RECOMMENDATION_SLOT or recommendation
               else absent.get(index, ()))
    if mismatch:
        ordinary['nd'] = ordinary['nb']
    return {key: ordinary[key] for key in WATCH_FIELDS if key in ordinary and key not in omitted}


def comparison_expected(index, *, mismatch=False, recommendation=False):
    readings = watch_expected(index, mismatch=mismatch, recommendation=recommendation)
    if 'sl' in readings:
        ws, we = watch_window(index)
        readings.update(ws=ws, we=we)
        estimate = watch_heart(index)
        if estimate is not None:
            readings['rh'] = estimate
    return readings


def mode_expected(mode, index):
    """What a check mode leaves stored for a night."""
    today = WATCH_DAYS - 1
    if mode == 'morning-recommendation':
        # The automatic reader checks today's recommendation and empty HRV, not yesterday:
        # today gets no HRV, and yesterday keeps only the estimate the watch gave it.
        if index == today:
            return {k: v for k, v in comparison_expected(index, recommendation=True).items() if k != 'hv'}
        rh = comparison_expected(index).get('rh')
        return {} if rh is None else {'rh': rh}
    return comparison_expected(index, mismatch=mode == 'mismatch' and index == today)


# Nights whose windows are the longest the watch accepts, so a reply callback has to bin every pair of
# both dates: 12 h across local midnight, and 24 h from a bin boundary (a window of 24 h needs one).
WINDOW_12H_INDEX = 56
WINDOW_24H_INDEX = 57


def watch_window(index):
    """The night's sleep window in epoch seconds, as the sleep reply gives it."""
    reply = watch_sleep(index, False)
    return reply['sleepStartTimestampGMT'] // 1000, reply['sleepEndTimestampGMT'] // 1000


def watch_months():
    month = WATCH_TODAY.year * 12 + WATCH_TODAY.month - 1
    for offset in range(-5, 1):
        n = month + offset
        first = date(n // 12, n % 12 + 1, 1)
        next_month = date((n + 1) // 12, (n + 1) % 12 + 1, 1)
        yield first, min(WATCH_TODAY, next_month - DAY)


def watch_running(first, last):
    def point(day, value):
        return {'calendarDate': str(day), 'generic': {'calendarDate': str(day), 'vo2MaxValue': value}}

    # Two early-month updates, an empty month, shuffled rows, conflicting dates,
    # other sports and an adjacent month must not displace the running point.
    value = {7: 42, 8: 47, 9: 46, 10: None, 11: 49, 12: 52}[first.month]
    rows = [point(last + DAY, 88),
            {'calendarDate': str(last), 'generic': point(first - DAY, 81)['generic']},
            {sport: point(last, 95)['generic'] for sport in ('cycling', 'rowing', 'unclassified')}]
    if value is not None:
        rows += [point(first + 3 * DAY, value), point(first, value - 2)]
    return rows


def watch_fitness():
    return {'age': (414, 412), 'vo2': (42, 47, 46, 49, 52)}


def local_wake_ms(day, seconds):
    return ((day - EPOCH).days * 86400 + seconds) * 1000


def watch_age_cases():
    today = str(WATCH_TODAY)
    dated = {'fitnessAge': 41.45, 'lastUpdated': today}
    # The expected tenths and relative days are independent of the watch decoder.
    return (
        ('dated-object', dated, 'match', 415, 0),
        ('dated-array', [dated], 'match', 415, 0),
        ('null-age', dict(dated, fitnessAge=None), 'missing response field', None, 0),
        # The live reply: a local timestamp on the requested date, with a fraction and no zone.
        ('timestamp', {'fitnessAge': 38.76, 'lastUpdated': f'{today}T08:14:31.0'}, 'match', 388, 0),
        ('timestamp-whole-seconds', [{'fitnessAge': 38.76, 'lastUpdated': f'{today}T23:59:59'}], 'match', 388, 0),
        ('timestamp-earlier-date', dict(dated, lastUpdated=f'{WATCH_TODAY - DAY}T08:14:31.0'), 'match', 415, -1),
        ('timestamp-zone', {'fitnessAge': 38.76, 'lastUpdated': f'{today}T00:30:00+02:00'},
         'present but unverified', 388, None),
        ('timestamp-bad-time', dict(dated, lastUpdated=f'{today}T24:00:00.0'), 'invalid/ambiguous', None, 0),
        ('timestamp-empty-fraction', dict(dated, lastUpdated=f'{today}T08:14:31.'), 'invalid/ambiguous', None, 0),
        ('absent-date', {'fitnessAge': 42.34, 'invalidReason': ''}, 'present but unverified', 423, None),
        ('missing-age', [{'lastUpdated': today}], 'missing response field', None, 0),
        ('earlier-date', dict(dated, lastUpdated=str(WATCH_TODAY - DAY)), 'match', 415, -1),
        ('future-date', dict(dated, lastUpdated=str(WATCH_TODAY + DAY)), 'invalid/ambiguous', None, 1),
        ('invalid-reason', [dict(dated, invalidReason='synthetic-invalid')], 'invalid/ambiguous', None, 0),
        ('nonnumeric-age', dict(dated, fitnessAge='41.45'), 'invalid/ambiguous', None, 0),
        ('zero-age', dict(dated, fitnessAge=0), 'invalid/ambiguous', None, 0),
        ('negative-age', [dict(dated, fitnessAge=-1)], 'invalid/ambiguous', None, 0),
        ('malformed-row', [42], 'invalid/ambiguous', None, None),
        ('nested-array', [[dated]], 'invalid/ambiguous', None, None),
        ('empty-array', [], 'missing response field', None, None),
        ('multiple-rows', [dated, dated], 'invalid/ambiguous', None, None),
    )


def watch_sleep(index, mismatch, *, origin=WATCH_ORIGIN):
    day = watch_day(index, origin=origin)
    row = sleep_summary(day, origin)
    if index in (WINDOW_12H_INDEX, WINDOW_24H_INDEX):
        wake = row['sleepEndTimestampGMT'] // 120000 * 120000
        row['sleepEndTimestampGMT'] = wake
        row['sleepStartTimestampGMT'] = wake - (43200 if index == WINDOW_12H_INDEX else 86400) * 1000
    if index == 25:
        del row['sleepEndTimestampLocal']
    row['sleepScores'].update({key: {'value': 81, 'qualifierKey': 'GOOD', 'optimalStart': 75,
                                    'optimalEnd': 100}
                               for key in ('stress', 'awakeCount', 'deepPercentage', 'lightPercentage',
                                           'remPercentage', 'restlessness')})
    for key in ('sleepNeed', 'nextSleepNeed'):
        row[key].update(sleepHistoryAdjustment=0, napAdjustment=-15, trainingAdjustment=10,
                        hrvAdjustment=5, feedback='GOOD_SLEEP', trainingFeedback='NO_CHANGE')
    if index == 23:
        del row['sleepScores']['overall'], row['nextSleepNeed']
    if mismatch:
        del row['sleepNeed']['actual']
    return row


def watch_recommendation(index, *, origin=WATCH_ORIGIN):
    day = watch_day(index, origin=origin)
    raw = sleep_summary(day, origin)
    return {'sleepNeed': {'calendarDate': str(day), 'baseline': raw['sleepNeed']['baseline']},
            'nextSleepNeed': {'calendarDate': str(day + DAY), 'actual': raw['nextSleepNeed']['actual']}}


def structured_sleep(row, day):
    row['sleepWindowConfirmed'] = True
    row['nextSleepNeed'].update(calendarDate=str(day + DAY), recommendedBedtimeStartMins=1320,
                                recommendedBedtimeEndMins=1360)
    for key in ('sleepNeed', 'nextSleepNeed'):
        row[key]['adjustments'] = [
            dict(source=source, adjustmentMinutes=value, impact=impact, confidence='HIGH',
                 feedbackKey='SLEEP_NEED_ADJUSTMENT', referenceCalendarDate=str(day))
            for source, value, impact in [('priorSleep', 30, 'INCREASE'), ('activity', 10, 'INCREASE'),
                                          ('naps', -15, 'DECREASE'), ('restoration', 5, 'INCREASE')]
        ]
    row['sleepStageSummary'] = [
        dict(stage=stage, seconds=seconds, percentOfSleep=percent, episodeCount=count,
             clockSource='WATCH_LOCAL_TIMESTAMP', confidence='HIGH')
        for stage, seconds, percent, count in [('DEEP', 5100, 20, 4), ('LIGHT', 13800, 54, 14),
                                               ('REM', 6390, 25, 7), ('AWAKE', 90, 1, 3)]
    ]
    row['detectionSignals'] = dict(source='WATCH', sourceVersion='SYNTHETIC_SLEEP_DETECTION_V2',
                                   heartRateCoverage=98, movementCoverage=100, validRespirations=2814,
                                   sensorStatus='COMPLETE', analysisType='OVERNIGHT')
    row['feedback'] = [dict(topic=topic, qualifier='NORMAL', comparison='PERSONAL_BASELINE',
                            feedbackKey='SLEEP_MEASUREMENT_WITHIN_USUAL_RANGE', detail='DEVICE_ESTIMATED')
                       for topic in ('duration', 'sleepStages', 'restlessness', 'respiration')]
    return row


def weight_entry(day, grams):
    stamp = (day - EPOCH).days * 86_400_000 + 25_200_000
    return {'samplePk': stamp, 'date': stamp, 'calendarDate': str(day), 'weight': grams, 'bmi': 24.7, 'bodyFat': 21.4,
            'bodyWater': 55.2, 'boneMass': 3200, 'muscleMass': 34800, 'physiqueRating': None, 'visceralFat': None,
            'metabolicAge': None, 'sourceType': 'INDEX_SCALE', 'timestampGMT': stamp, 'weightDelta': -200.0}


def weight_range(first, last):
    """Garmin's daily weight range in full: the two newest dates weighed, the totals and the neighbouring entries."""
    days = list(dates(first, last))[-2:]
    summaries = [{'summaryDate': str(day), 'numOfWeightEntries': 1, 'minWeight': 78000.0 + 100 * i,
                  'maxWeight': 78000.0 + 100 * i, 'latestWeight': weight_entry(day, 78000.0 + 100 * i),
                  'allWeightMetrics': [weight_entry(day, 78000.0 + 100 * i)]} for i, day in enumerate(days)]
    average = weight_entry(days[-1], 78050.0)
    average.update({'from': average['date'], 'until': average['date']})
    return {'dailyWeightSummaries': summaries, 'totalAverage': average,
            'previousDateWeight': weight_entry(first - DAY, 78200.0), 'nextDateWeight': weight_entry(last + DAY, None)}


def watch_payload(source, first, last, mismatch=False, recommendation=False, structured=False, *, origin=WATCH_ORIGIN):
    # Different gaps across the reversed collections catch a positional join.
    if source == 'token':
        return WATCH_TOKEN
    if source == 'sleep':
        rows = []
        indices = range(first, last + 1) if structured else range(last, first - 1, -1)
        for i in indices:
            if i == 17:
                continue
            if i == RECOMMENDATION_SLOT or (recommendation and i == WATCH_DAYS - 1):
                rows.append(watch_recommendation(i, origin=origin))
            else:
                row = watch_sleep(i, mismatch and i == WATCH_DAYS - 1, origin=origin)
                rows.append(structured_sleep(row, watch_day(i, origin=origin)) if structured else row)
        return rows
    if source == 'hr':
        return daily_heart_rate(watch_day(last, origin=origin))
    if source == 'hrv':
        summaries = []
        indices = range(first, last + 1) if structured else range(last, first - 1, -1)
        for i in indices:
            if i not in (17, 19):
                row = hrv(watch_day(i, origin=origin), origin)
                if structured:
                    row.update(feedbackPhrase='HRV_BALANCED', measurementStatus='DEVICE_ESTIMATED_OVERNIGHT',
                               readingStartTimestampLocal=f'{watch_day(i, origin=origin)}T00:07:30.000',
                               readingEndTimestampLocal=f'{watch_day(i, origin=origin)}T06:51:27.000', validSampleCount=2940)
                summaries.append(row)
        return {'hrvSummaries': summaries}
    if source == 'weight':
        return weight_range(watch_day(first, origin=origin), watch_day(last, origin=origin))
    day = watch_day(last, origin=origin)
    if source == 'age':
        return fitness_age(day, origin)
    if source == 'vo2':
        return watch_running(watch_day(first, origin=origin), day)
    raise ValueError('unknown fixture source')


# Garmin's all-day heart rate: one [ms, bpm|null] pair every 120 s on the epoch grid, for a local
# calendar date. The fixture's watch is at UTC, so the date is the UTC day.
HEART_DIP = (7200, 9000)  # seconds into the UTC day (02:00-02:30), inside every night's window
HEART_GAP_INDEX = 20      # this date has no pairs from 02:00 to 02:16
HEART_BLANK_INDEX = 52    # this date has no pairs before 07:00: its night has no 12-bin window


def heart_rate(when):
    """The invented bpm at an epoch second on the 120 s grid."""
    day, into = divmod(when, 86400)
    b = when // 120
    if HEART_DIP[0] <= into < HEART_DIP[1]:
        return 47 + b * 5 % 3 + day % 4
    return 60 + b * 7 % 9


def daily_heart_rate(day):
    """The invented dailyHeartRate reply for a local date: about 700 pairs, 0.5% null, a few
    readings outside 30-240 bpm, one 16 min gap and one date with a blank night. Its other fields,
    resting heart rate included, are not used."""
    index = (day - WATCH_ORIGIN).days
    start = (day - EPOCH).days * 86400
    pairs = []
    for when in range(start, start + 86400, 120):
        into = when - start
        if index == HEART_GAP_INDEX and 7200 <= into < 8160:
            continue
        if index == HEART_BLANK_INDEX and into < 7 * 3600:
            continue
        b = when // 120
        bpm = heart_rate(when)
        if (b * 13 + start // 86400) % 199 == 0:
            bpm = None
        elif (b * 11 + start // 86400) % 331 == 5:
            bpm = 255 if b % 2 else 12
        pairs.append([when * 1000, bpm])
    return {'userProfilePK': 4242, 'calendarDate': str(day),
            'startTimestampGMT': f'{day}T00:00:00.0', 'endTimestampGMT': f'{day + DAY}T00:00:00.0',
            'startTimestampLocal': f'{day}T00:00:00.0', 'endTimestampLocal': f'{day + DAY}T00:00:00.0',
            'maxHeartRate': 151, 'minHeartRate': 41, 'restingHeartRate': 99, 'lastSevenDaysAvgRestingHeartRate': 98,
            'heartRateValueDescriptors': [{'key': 'timestamp', 'index': 0}, {'key': 'heartrate', 'index': 1}],
            'heartRateValues': pairs}


def heart_dates(index):
    """The date indices (relative to WATCH_ORIGIN) a night's window touches."""
    ws, we = watch_window(index)
    origin = (WATCH_ORIGIN - EPOCH).days
    return ws // 86400 - origin, (we - 1) // 86400 - origin


def watch_heart(index):
    """The night's estimate from Garmin's all-day heart rate, by the reference rule; None for no estimate."""
    first, last = heart_dates(index)
    samples = [(ms // 1000, bpm) for k in range(first, last + 1)
               for ms, bpm in daily_heart_rate(watch_day(k))['heartRateValues'] if bpm is not None]
    return overnight_estimate(samples, *watch_window(index))


def watch_heart_dates():
    """The dates an import reads: those a window of a night with a sleep window touches."""
    touched = set()
    for index in range(WATCH_DAYS):
        if 'sl' in watch_expected(index):
            first, last = heart_dates(index)
            touched.update(range(first, last + 1))
    return sorted(touched)


OVERNIGHT_BIN = 120
OVERNIGHT_SPAN = 15
OVERNIGHT_COVER = 12
OVERNIGHT_BPM = (30, 240)


def half_up(value):
    return math.floor(value + Fraction(1, 2))


def overnight_bins(passes):
    """The ring's value per bin number from heart-rate passes of (epoch seconds, bpm).

    A pass holds a bin's exact mean, rounded half up to a whole bpm. A bin an
    earlier pass already holds takes the rounded mean of that value and the
    pass's mean. Samples outside 30-240 bpm are ignored.
    """
    ring = {}
    for samples in passes:
        sums = {}
        for when, bpm in samples:
            if OVERNIGHT_BPM[0] <= bpm <= OVERNIGHT_BPM[1]:
                total, count = sums.get(when // OVERNIGHT_BIN, (0, 0))
                sums[when // OVERNIGHT_BIN] = (total + bpm, count + 1)
        for b, (total, count) in sums.items():
            mean = Fraction(total, count)
            ring[b] = half_up(mean if b not in ring else (ring[b] + mean) / 2)
    return ring


def overnight_estimate(samples, ws, we, *, passes=None):
    """Raring's overnight estimate: the lowest mean of 15 consecutive bins lying
    wholly inside [ws, we) with at least 12 holding a value, rounded half up.

    `samples` is one pass; `passes` several. None when no window qualifies.
    """
    ring = overnight_bins(passes if passes is not None else [samples])
    first = -(-ws // OVERNIGHT_BIN)
    last = we // OVERNIGHT_BIN - OVERNIGHT_SPAN
    best = None
    for start in range(first, last + 1):
        held = [ring[b] for b in range(start, start + OVERNIGHT_SPAN) if b in ring]
        if len(held) >= OVERNIGHT_COVER:
            mean = Fraction(sum(held), len(held))
            best = mean if best is None else min(best, mean)
    return None if best is None else half_up(best)


def overnight_hr(when, dips=()):
    """The synthetic night's heart rate at an epoch second: a minute-by-minute
    pattern of 58-68 bpm, lowered by `depth` inside each [first, last) dip."""
    bpm = 58 + (when // 60 * 7) % 11
    return bpm - sum(depth for first, last, depth in dips if first <= when < last)


def overnight_night(first, last, dips=()):
    """One sample a minute from `first` up to `last`."""
    return [(when, overnight_hr(when, dips)) for when in range(first, last, 60)]


def overnight_seed():
    """The ring a closed case starts with, its newest bin, and the estimate it gives.

    It holds the night before last night's window (index WATCH_DAYS - 2) and an
    hour either side. It stops before last night's window ends, as a ring does
    for a morning read before the watch has finished the night; that night
    gets no estimate.
    """
    index = WATCH_DAYS - 2
    reply = sleep_summary(watch_day(index), WATCH_ORIGIN)
    ws, we = reply['sleepStartTimestampGMT'] // 1000, reply['sleepEndTimestampGMT'] // 1000
    samples = overnight_night(ws - 3600, we + 3600, [(ws + 9000, ws + 10800, 9)])
    bins = overnight_bins([samples])
    top = max(bins)
    ring = [0] * 720
    for b, value in bins.items():
        ring[b % 720] = value
    return ring, top, index, overnight_estimate(samples, ws, we)


CLOCK_BASE = (WATCH_TODAY - EPOCH).days * 86400
# A closed turn whose clock is after the night's window ends, and the heart rate
# of a night the service bins itself: 66 bpm, 57 bpm for 30 minutes on the bin grid.
BINNING_CLOCK = 25800
BINNING_DIP = (CLOCK_BASE + 20400, CLOCK_BASE + 22200)


def overnight_plateau(first, last):
    """One sample a minute on the minute grid from `first` up to `last`."""
    start = -(-first // 60) * 60
    return [(when, 57 if BINNING_DIP[0] <= when < BINNING_DIP[1] else 66) for when in range(start, last, 60)]


def overnight_binning(previous, clock=BINNING_CLOCK):
    """The ring a closed case starts with when the service bins the rest of the night itself,
    its newest bin, the estimate once the passes have read up to the clock, and the bin the ring ends at.

    The ring holds this morning's night (index WATCH_DAYS - 1) from an hour before its window up to the
    collector's last pass at `previous` seconds on the clock; the passes up to `clock` then supply the rest."""
    reply = sleep_summary(watch_day(WATCH_DAYS - 1), WATCH_ORIGIN)
    ws, we = reply['sleepStartTimestampGMT'] // 1000, reply['sleepEndTimestampGMT'] // 1000
    seed = overnight_plateau(ws - 3600, CLOCK_BASE + previous)
    bins = overnight_bins([seed])
    ring = [0] * 720
    for b, value in bins.items():
        ring[b % 720] = value
    whole = overnight_plateau(ws - 3600, CLOCK_BASE + clock)
    return ring, max(bins), overnight_estimate(whole, ws, we), max(overnight_bins([whole]))


def monkey_literal(value):
    if isinstance(value, dict):
        return '{' + ', '.join(f'{json.dumps(k)} => {monkey_literal(v)}' for k, v in value.items()) + '}'
    if isinstance(value, list):
        return '[' + ', '.join(map(monkey_literal, value)) + ']'
    if isinstance(value, int) and value > 2147483647:
        return f'{value}L'
    return json.dumps(value)


# Finds how much the registered service holds, beyond its unprobed twin, while the SDK still delivers each
# reply. It holds a ballast across a probe of the same request (the loopback server answers "probe=1" with
# the same body and doesn't advance its sequence) and grows the ballast until the SDK stops delivering a
# successful reply. It reports the heap in use as the last delivered probe arrived; the runner takes away
# what the unprobed twin had in use as the real reply arrived, so the ballast, its header and everything
# else the prober holds at that moment are measured rather than assumed.
# - A bisection was tried first. A refused probe leaves the heap different for the next one, so it
#   disagreed with the ascending run. The ascending run only ever follows deliveries: it starts with an
#   empty ballast and climbs in steps of SPARE_STEP. The prober itself holds about 1 KB, so a reply it can't
#   deliver even then has less spare than it can measure, and counts as nothing.
# - The app calls the transport with its last reply still in memory, so the first probe goes out as the
#   app calls, with nothing new allocated and its result ignored.
# - The request's address and authorization wait in Storage, so a probe in flight holds only its ballast
#   and the objects a real request holds. A real request's address ends "probe=0", the same length.
SPARE_STEP = 8
# A reply still delivered at this size has more than the goal to spare. A turn has to finish its probes
# within the service's 30 s.
SPARE_LAST = 1216
SPARE_PROBE = '''(:background)
module PersonalSpare {
    var active = false;
    var passed = -1;
    var held = 0;
    var ballast = null;
    var _probe;
    var _authorization;
    var _source;
    function start(probe, options, source, reply) {
        _probe = probe;
        _authorization = options[:headers]["Authorization"];
        _source = source;
        active = true;
        passed = -1;
        held = 0;
        Communications.makeWebRequest(probe + "1", null, options, reply);
    }
    function probed(code, used, reply) as Void {
        var size = ballast == null ? 0 : ballast.size();
        ballast = null;
        var first = _probe != null;
        if (first) {
            Storage.setValue("spareRequest", [_probe, _authorization, _source]);
            _probe = null;
            _authorization = null;
            _source = null;
        }
        var saved = Storage.getValue("spareRequest");
        var address = saved[0];
        var source = saved[2];
        var delivered = code == 200 || (code == 204 && source.equals("hrv"));
        if (!first && delivered) {
            passed = size;
            held = used;
        }
        var options = {
            :method => source.equals("token") ? Communications.HTTP_REQUEST_METHOD_POST : Communications.HTTP_REQUEST_METHOD_GET,
            :headers => {"Authorization" => saved[1]},
            :responseType => source.equals("hrv") ? Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON :
                Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN};
        var next = passed < 0 ? 0 : passed + SPARE_STEP;
        var stop = !first && !delivered ? code : next > SPARE_LAST ? "last" :
            next > 0 && next > System.getSystemStats().freeMemory - 512 ? "heap" : null;
        if (stop != null) {
            active = false;
            Storage.deleteValue("spareRequest");
            System.println("SERVICE spare " + source + " " + passed + " " + held + " " + stop);
            address += "0";
        } else {
            ballast = new [next]b;
            address += "1";
        }
        Communications.makeWebRequest(address, null, options, reply);
    }
}
'''.replace('SPARE_LAST', str(SPARE_LAST)).replace('SPARE_STEP', str(SPARE_STEP))


def personal_transport(code, *, background_port=None, measure_spare=False, replay=False):
    """Check each request before its loopback adapter sends it on.

    With replay, the service transport is the memory replay's, whose addresses end in a probe mark. With
    measure_spare too, it first finds, for each request of a turn that PersonalServiceProbe marks as
    measured, the most it could hold in addition and still have the SDK deliver the reply."""
    _, begin, rest = code.partition('class PersonalCheckTransport {')
    adapter, end, rest = rest.partition('\nclass PersonalTransportRejection')
    _, reply, rest = rest.partition('class PersonalCheckReply {')
    reply_body, finish, _ = rest.partition('\nmodule PersonalCheckData')
    if not all((begin, end, reply, finish)):
        raise ValueError('comparison transport hooks changed')
    def bind(old, new):
        nonlocal adapter
        if adapter.count(old) != 1:
            raise ValueError('comparison transport hook changed')
        adapter = adapter.replace(old, new)

    bind('PersonalCheckData.fail("unexpected logical SDK request");',
         'System.println("PERSONAL FAIL unexpected logical SDK request");')
    bind('        var auth = token ? "ApiKey " + PersonalFixture.key() : "Bearer " + PersonalFixture.token();\n', '')
    bind('!auth.equals(headers["Authorization"])', '!PersonalFixture.authorized(token, headers["Authorization"])')
    if background_port is not None:
        # The service image holds only the SDK option checks; the loopback
        # server checks each method, path and exact Authorization in order.
        # The full comparison adapter costs the service about 1 KB of heap.
        return ('''import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
(:background)
class PersonalServiceTransport {
    function invoke(url, params, options, callback) {
        var path = url.find(PersonalReads.HOST + "/") == 0 ? url.substring(PersonalReads.HOST.length(), null) : "";
        var token = path.equals(PersonalReads.TOKEN);
        var headers = options[:headers];
        if (path.length() == 0 || params != null || options.size() != 3 || !(headers instanceof Dictionary) ||
                headers.size() != 1 || options[:method] != (token ? Communications.HTTP_REQUEST_METHOD_POST :
                Communications.HTTP_REQUEST_METHOD_GET) || options[:responseType] != (path.find("/hrv-") == 0 ?
                Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON : Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN)) {
            System.println("PERSONAL FAIL unexpected logical SDK request");
            callback.invoke(-1, null);
            return;
        }
        var source = token ? "token" : path.find("/sleep-") == 0 ? "sleep" : path.find("/weight-") == 0 ? "weight" : "hrv";
        var address = ''' + monkey_literal(f'http://127.0.0.1:{background_port}') + ''' + path;
        var reply = new Lang.Method(new PersonalServiceReply(source, callback), :received);
''' + ('''        address += path.find("?") == null ? "?probe=" : "&probe=";
''' if replay else '') + '''''' + ('''        if (PersonalServiceProbe.measuring) {
            PersonalSpare.start(address, options, source, reply);
            return;
        }
''' if measure_spare else '') + '''        Communications.makeWebRequest(address''' + (' + "0"' if replay else '') + ''', null, options, reply);
    }
}
(:background)
class PersonalServiceReply {
    private var _source;
    private var _callback;
    function initialize(source, callback) { _source = source; _callback = callback; }
    function received(code as Number, body as Null or Dictionary or String or PersistedContent.Iterator) as Void {
        // Before anything else is built, so the probed and unprobed images sample the same moment.
        var used = System.getSystemStats().usedMemory;
''' + ('''        if (PersonalSpare.active) {
            body = null;
            PersonalSpare.probed(code, used, method(:received));
            return;
        }
''' if measure_spare else '') + '''        System.println("SERVICE reply " + _source + " " + code + " " + used);
        _callback.invoke(code == 507 && _source.equals("sleep") ? Communications.NETWORK_RESPONSE_OUT_OF_MEMORY : code, body);
    }
}
''' + (SPARE_PROBE if measure_spare else ''))
    bind('var reply = new PersonalCheckReply(source, callback);',
         'if (PersonalFixture.requested != null && !PersonalFixture.requested.invoke(source, callback)) { return; }\n'
         '        var reply = new PersonalCheckReply(source, callback);')
    prefix, hook, _ = reply_body.partition('        PersonalCheckData.sample(_source);')
    if not hook:
        raise ValueError('comparison reply hook changed')
    return ('import Toybox.Communications;\nimport Toybox.Lang;\nimport Toybox.PersistedContent;\nimport Toybox.System;\n'
            + begin + adapter + '\n' + reply + prefix + '''        if (PersonalFixture.replied != null) { PersonalFixture.replied.invoke(_source, _callback, code, body); }
        else { _callback.invoke(code, body); }
    }
}
''')


def walk_transport(test_source, port, *, foreground=True):
    code = (test_source / 'PersonalCheck.mc').read_text()
    service = personal_transport(code, background_port=port)
    adapter = personal_transport(code) if foreground else ''
    return service + adapter + f'''module PersonalFixture {{
    var requested = null;
    var replied = null;
    function baseUrl() {{ return "http://127.0.0.1:{port}"; }}
    function key() {{ return {monkey_literal(API_KEY)}; }}
    function authorized(exchange, header) {{
        return (exchange ? "ApiKey " + key() : "Bearer " + {monkey_literal(WATCH_TOKEN)}).equals(header);
    }}
}}
'''


def monkey_fixture(mode, base_url, controls=False):
    today = WATCH_DAYS - 1
    mode_value = ('Store.get("personalControlClock") == null ? "controls" : "controls-resume"'
                  if mode == 'controls' else monkey_literal(mode))
    lines = ['module PersonalFixture {',
             f'    function mode() {{ return {mode_value}; }}',
             f'    function baseUrl() {{ return {monkey_literal(base_url)}; }}',
             f'    function today() {{ return {WATCH_TODAY:%Y%m%d}; }}',
             f'    function key() {{ return {monkey_literal(API_KEY)}; }}',
             f'    function token() {{ return {monkey_literal(WATCH_TOKEN)}; }}',
             '    function age(body, day) { return PersonalForegroundReads.PersonalFitness.age(body, day); }',
             '    function mapSleep(body, first, last) { return PersonalForegroundReads.PersonalRanges.sleepRows(body, first, last); }',
             '    function seed() {',
             *(['        Store.put(PersonalReads.KEY, {"version" => 1, "revision" => 1, "key" => key()});']
               if mode in ('history', 'oversize', 'weekly', 'mismatch', 'opening', *MORNING_MODES) else []),
             '    }',
             '    function start(mode, now, done, progress, weeklyDone) {',
             '        return ' + {
                 **dict.fromkeys(('history', 'oversize'), 'PersonalForegroundReads.history(now, done, progress, false, true, false)'),
                 'weekly': 'PersonalForegroundReads.weekly(now, weeklyDone, false, true)',
                 'opening': 'PersonalForegroundReads.opening(now, done)',
                 'mismatch': 'PersonalForegroundReads.sync(now, done, false, true)',
                 **dict.fromkeys(MORNING_MODES, 'PersonalReads.morning(now, done, false, true)'),
             }.get(mode, 'false') + ';',
             '    }',
             '    function controls(done) { ' + ('PersonalReadsControls.run(done);' if controls else '') + ' }',
             '    function ageCases() { return [']
    if mode == 'fitness-age':
        for name, body, outcome, tenths, offset in watch_age_cases():
            lines.append(f'        {monkey_literal([name, body, tenths if outcome == "match" else None, offset])},')
    lines.extend(['    ]; }', '    function expected(index) {', '        switch (index) {'])
    for index in range(WATCH_DAYS):
        readings = mode_expected(mode, index)
        lines.append(f'        case {index}: return {monkey_literal(readings)};')
    control = watch_recommendation(RECOMMENDATION_SLOT)
    control.update(calendarDate='', sleepEndTimestampLocal=local_wake_ms(watch_day(RECOMMENDATION_SLOT), 32400),
                   awakeSleepSeconds=1800)
    ages = [[(watch_day(i) - EPOCH).days, years] for i, years in zip((today - 30, today), watch_fitness()['age'])]
    months = [[first.year * 12 + first.month - 1, v] for (first, _), v in zip(
        watch_months(), (42, 47, 46, None, 49, 52)) if v is not None]
    # Outside the like-for-like history: the same shifted wall clock as text is
    # left unread, and as local epoch milliseconds, Garmin's form, is read.
    shifted_index = 25
    shifted_day = watch_day(shifted_index) + DAY
    shifted_seconds = 24687
    lines.extend(['        }', '        return {};', '    }',
                  f'    function nestedWake() {{ return {monkey_literal(control)}; }}',
                  '    function shiftedWake() { return { '
                  f':index => {shifted_index}, :text => "{shifted_day}T06:51:27.000+02:00", '
                  f':ms => {local_wake_ms(shifted_day, shifted_seconds)}L, :relative => {86400 + shifted_seconds} }}; }}',
                  f'    function fitness() {{ return {{ :age => {monkey_literal(ages)}, :vo2 => {monkey_literal(months)} }}; }}',
                  '}', ''])
    return '\n'.join(lines)
