"""An invented Garmin Personal API served over HTTPS inside the watch-trial sandbox.

Every value is derived from the calendar date alone, so a check can work out what the watch should hold
without asking the server or the app. A morning's sleep and HRV appear at the times its date is given,
as a phone sync would deliver them, and scripted faults answer with an error for a while.
"""
import importlib
import json
import ssl
import threading
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit
from zoneinfo import ZoneInfo

fixture = importlib.import_module('personal-fixtures')

HOST = 'personal.connectapi.garmin.com'
TOKEN_PATH = '/personalapitoken-service/personal-api/personal-api-key/token'
API_KEY = fixture.API_KEY
TOKEN = 'synthetic.' + 't' * 1100 + '.signature'
DAY = timedelta(days=1)
# Local seconds after midnight.
WAKE = 6 * 3600 + 45 * 60


def night(day):
    """The invented night that ends on `day`, in the units the watch stores."""
    n = day.toordinal()
    return {'sleep_s': 24600 + 300 * (n % 7), 'awake_s': 1200, 'wake_s': WAKE + 60 * (n % 11),
            'need_min': 470 + n % 5, 'baseline_min': 460 + n % 5, 'next_need_min': 480 + n % 6,
            'hrv': 55 + n % 9, 'score': 74 + n % 13}


def low_heart(day):
    """The bpm held from 03:00 to 03:40 on `day`, the lowest of that night."""
    return 47 + day.toordinal() % 4


def heart_rate(day, second):
    """The invented all-day heart rate at a local second of `day`, one value for each two minutes."""
    if 3 * 3600 <= second < 3 * 3600 + 40 * 60:
        return low_heart(day)
    if second < WAKE or second >= 23 * 3600:
        return 56 + second // 120 % 3
    return 68 + second // 120 % 9


def epoch(day, second, zone):
    return int((datetime(day.year, day.month, day.day, tzinfo=zone) + timedelta(seconds=second)).timestamp())


def sleep_reply(day, zone):
    row = night(day)
    end = epoch(day, row['wake_s'], zone)
    start = end - row['sleep_s'] - row['awake_s']
    local = (day.toordinal() - date(1970, 1, 1).toordinal()) * 86400 + row['wake_s']
    return {'calendarDate': str(day), 'sleepTimeSeconds': row['sleep_s'], 'awakeSleepSeconds': row['awake_s'],
            'sleepWindowConfirmed': True, 'sleepStartTimestampGMT': start * 1000, 'sleepEndTimestampGMT': end * 1000,
            'sleepEndTimestampLocal': local * 1000,
            'sleepScores': {'overall': {'value': row['score'], 'qualifierKey': 'GOOD'}},
            'sleepNeed': {'calendarDate': str(day), 'actual': row['need_min'], 'baseline': row['baseline_min']},
            'nextSleepNeed': {'calendarDate': str(day + DAY), 'actual': row['next_need_min'],
                              'baseline': row['baseline_min']},
            'deepSleepSeconds': 5100, 'lightSleepSeconds': 13800, 'remSleepSeconds': 5700}


def hrv_reply(day):
    return {'calendarDate': str(day), 'lastNightAvg': night(day)['hrv'], 'weeklyAvg': 58, 'lastNight5MinHigh': 78,
            'status': 'BALANCED', 'baseline': {'balancedLow': 50, 'balancedUpper': 66, 'lowUpper': 43}}


def heart_reply(day, zone, until, bpm=None):
    first, last = epoch(day, 0, zone), epoch(day + DAY, 0, zone)
    bpm = bpm or (lambda when: heart_rate(day, when - first))
    pairs = [[when * 1000, value] for when in range(first, min(last, until), 120)
             if (value := bpm(when)) is not None]
    return {'calendarDate': str(day), 'heartRateValueDescriptors': [{'key': 'timestamp', 'index': 0},
                                                                   {'key': 'heartrate', 'index': 1}],
            'heartRateValues': pairs}


def weight_grams(day):
    return 81000 - (day.toordinal() % 40) * 25


class World:
    """What Garmin holds at each moment.

    `arrivals` maps a date to {'sleep': epoch, 'hrv': epoch}, when that morning's reading becomes readable;
    a date not named arrives at its wake time plus `delay`. `faults` are {'from', 'to', 'status'} windows.
    `bpm` overrides the all-day heart rate by instant.
    """

    def __init__(self, zone, arrivals=None, faults=(), delay=1800, missing=(), bpm=None):
        self.bpm = bpm
        self.zone = ZoneInfo(zone)
        self.arrivals = {date.fromisoformat(k): v for k, v in (arrivals or {}).items()}
        self.faults = list(faults)
        self.delay = delay
        self.missing = {date.fromisoformat(k) for k in missing}

    def arrived(self, day, kind, now):
        if day in self.missing:
            return False
        at = self.arrivals.get(day, {}).get(kind, epoch(day, night(day)['wake_s'], self.zone) + self.delay)
        return at is not None and now >= at

    def fault(self, now):
        return next((f['status'] for f in self.faults if f['from'] <= now < f['to']), None)

    def answer(self, target, now):
        """(status, body, dates returned) for one GET."""
        parts = urlsplit(target)
        path, query = parts.path, parse_qs(parts.query)
        if path.startswith('/sleep-service/'):
            first, last = date.fromisoformat(query['startDate'][0]), date.fromisoformat(query['endDate'][0])
            days = [d for d in fixture.dates(first, last) if self.arrived(d, 'sleep', now)]
            return 200, [sleep_reply(d, self.zone) for d in days], days
        if path.startswith('/hrv-service/hrv/daily/'):
            first, last = (date.fromisoformat(v) for v in path.split('/')[-2:])
            days = [d for d in fixture.dates(first, last) if self.arrived(d, 'hrv', now)]
            return (200, {'hrvSummaries': [hrv_reply(d) for d in days]}, days) if days else (204, None, days)
        if path.startswith('/wellness-service/'):
            day = date.fromisoformat(query['date'][0])
            return 200, heart_reply(day, self.zone, now, self.bpm), [day]
        if path.startswith('/fitnessage-service/'):
            day = date.fromisoformat(path.split('/')[-1])
            return 200, fixture.fitness_age(day, date(2026, 1, 1)), [day]
        if path.startswith('/metrics-service/'):
            first, last = (date.fromisoformat(v) for v in path.split('/')[-2:])
            return 200, [fixture.maxmet(last, date(2026, 1, 1))], [last]
        if path.startswith('/weight-service/'):
            first, last = (date.fromisoformat(v) for v in path.split('/')[-2:])
            today = datetime.fromtimestamp(now, self.zone).date()
            days = [d for d in fixture.dates(first, last)
                    if d <= today and d not in self.missing and d.toordinal() % 3 != 1
                    and now >= epoch(d, 7 * 3600, self.zone)]
            rows = []
            for d in days:
                stamp = epoch(d, 7 * 3600, self.zone) * 1000
                entry = {'samplePk': stamp, 'date': stamp, 'calendarDate': str(d), 'weight': weight_grams(d),
                         'bodyFat': 21.4, 'sourceType': 'INDEX_SCALE', 'timestampGMT': stamp}
                rows.append({'summaryDate': str(d), 'numOfWeightEntries': 1, 'latestWeight': entry,
                             'allWeightMetrics': [entry]})
            return 200, {'dailyWeightSummaries': rows}, days
        return 404, None, []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def serve(self):
        server = self.server
        # An accelerated scenario sends its own time with each request.
        now = int(self.headers.get('X-Sim-Time') or server.clock())
        length = int(self.headers.get('Content-Length') or 0)
        self.rfile.read(min(length, 1024))
        days, body, fault = [], None, server.world.fault(now)
        expected = 'ApiKey ' + API_KEY if self.path == TOKEN_PATH else 'Bearer ' + TOKEN
        if self.headers.get('Authorization') != expected or self.headers.get('Host') != HOST:
            status = 401
        elif fault is not None:
            status = fault
        elif (self.command, self.path) == ('POST', TOKEN_PATH):
            status, body = 200, TOKEN
        elif self.command == 'GET':
            status, body, days = server.world.answer(self.path, now)
        else:
            status = 404
        text = isinstance(body, str)
        wire = b'' if body is None else (body if text else json.dumps(body, separators=(',', ':'))).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'text/plain' if text else 'application/json')
        self.send_header('Content-Length', str(len(wire)))
        self.end_headers()
        self.wfile.write(wire)
        server.record({'at': now, 'method': self.command, 'target': self.path, 'status': status, 'bytes': len(wire),
                       'injected_fault': fault is not None, 'first': str(min(days)) if days else None,
                       'last': str(max(days)) if days else None})

    do_GET = serve
    do_POST = serve


def serve(world, tls, record, clock):
    """Starts the server on 127.0.0.1:443 and returns it; `record` receives one dict for each request."""
    server = ThreadingHTTPServer(('127.0.0.1', 443), Handler)
    server.daemon_threads = True
    server.world, server.record, server.clock = world, record, clock
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(tls / 'server.pem', tls / 'server.key')
    server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server
