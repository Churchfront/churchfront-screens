#!/usr/bin/env python3
"""A stand-in Planning Center Services API for testing CueScreens's import.

  python3 Tools/dev/pco_mock.py            # serves on 127.0.0.1:57190
  CUESCREENS_PCO_BASE=http://127.0.0.1:57190 <app>

Answers in Planning Center's JSON:API shape (data, attributes, relationships,
included) for one service type with one upcoming plan and four past ones. The test song's words
are invented for this test. Every request must carry Basic auth.
"""
import json, base64
from http.server import BaseHTTPRequestHandler, HTTPServer

ST = {"type": "ServiceType", "id": "111", "attributes": {"name": "Sunday Morning"}}
PLAN = {"type": "Plan", "id": "9001", "attributes": {"title": "Mary and Martha", "dates": "October 4, 2026",
        "sort_date": "2026-10-04T09:00:00Z", "series_title": None}}

def item(i, seq, title, kind, song=None, arr=None, key=None):
    rel = {}
    if song: rel["song"] = {"data": {"type": "Song", "id": song}}
    if arr: rel["arrangement"] = {"data": {"type": "Arrangement", "id": arr}}
    if key: rel["key"] = {"data": {"type": "Key", "id": key}}
    return {"type": "Item", "id": str(i), "attributes": {"title": title, "item_type": kind, "sequence": seq}, "relationships": rel}

ITEMS = [
    item(1, 1, "Worship", "header"),
    item(2, 2, "Praise", "song", song="s1", arr="a1", key="k1"),
    item(3, 3, "Morning Light (Test Song)", "song", song="s2", arr="a2", key="k2"),
    item(4, 4, "Announcements", "header"),
    item(5, 5, "Announcements - Oct 4", "item"),
    item(6, 6, "Message", "header"),
    item(7, 7, "Mary and Martha", "item"),
    item(8, 8, "Response", "header"),
    item(9, 9, "Prayer Team Moment", "item"),
]
INCLUDED = [
    {"type": "Song", "id": "s1", "attributes": {"title": "Praise", "author": "Elevation Worship", "ccli_number": 7206938}},
    {"type": "Arrangement", "id": "a1", "attributes": {"name": "Default", "sequence": [], "lyrics": "", "chord_chart": ""}},
    {"type": "Key", "id": "k1", "attributes": {"name": "A", "starting_key": "A"}},
    {"type": "Song", "id": "s2", "attributes": {"title": "Morning Light (Test Song)", "author": "Test Writer", "ccli_number": 1234567}},
    {"type": "Arrangement", "id": "a2", "attributes": {
        "name": "Sunday", "sequence": ["Verse 1", "Chorus", "Verse 2", "Chorus"], "chord_chart_key": "G",
        "lyrics": "Verse 1\nMorning light across the field\nEvery door is open wide\n\nLift your eyes and see it now\nGrace is waiting just outside\n\nChorus\nSing it out sing it loud\nHe is here in this crowd\n\nVerse 2\nEvening falls but not the song\nStill the candle in the night",
        "chord_chart": "Verse 1\n[G]Morning light across the [C]field\nEvery [D]door is open wide\n[G]Lift your eyes and see it [C]now\nGrace is [D]waiting just out[G]side\n\nChorus\n[C]Sing it out sing it [G]loud\n[D]He is here in this [Em]crowd\n\nVerse 2\n[G]Evening falls but not the [C]song\nStill the [D]candle in the night"}},
    {"type": "Key", "id": "k2", "attributes": {"name": "A", "starting_key": "A"}},
]

# Four Sundays already held, with one usual service: the same lines most weeks, numbered or not.
def past(n, extra=None):
    lines = [("Countdown", "header"), ("CÉLÉBRATION & PRIÈRE", "header"), (f"Song {n}A", "song"), (f"Song {n}B", "song"),
             (f"{n}. Bienvenue", "item"), ("Prédication", "header"), ("Final", "item")]
    if n == 1:      # one Sunday with a prayer between two songs, and a song after the message
        lines.insert(3, ("Prière d'un invité", "item")); lines.insert(-1, ("Song 1C", "song"))
    if extra: lines.insert(5, (extra, "item"))
    return [item(n * 100 + i, i, t, k, *(("s3", "a3") if t == "Song 1C" else ())) for i, (t, k) in enumerate(lines)]
# A song with no CCLI number: Planning Center sends null.
UNNUMBERED = [
    {"type": "Song", "id": "s3", "attributes": {"title": "Song 1C", "author": None, "ccli_number": None}},
    {"type": "Arrangement", "id": "a3", "attributes": {"name": "Default", "sequence": [], "lyrics": "Verse 1\nA line made up for this test\nAnd another line", "chord_chart": None}},
]
PAST = {"8001": past(1), "8002": past(2, "Baptême"), "8003": past(3, "Baptême"), "8004": past(4, "Invité spécial")}
PAST_PLANS = [{"type": "Plan", "id": i, "attributes": {"title": "", "dates": f"September {6 + 7 * n}, 2026",
               "sort_date": f"2026-09-{6 + 7 * n:02d}T09:00:00Z"}} for n, i in enumerate(PAST)][::-1]

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Basic ") or ":" not in base64.b64decode(auth[6:]).decode():
            return self.send(401, {"errors": [{"title": "Unauthorized"}]})
        p = self.path.split("?")[0]
        if p == "/services/v2/service_types": return self.send(200, {"data": [ST]})
        if p == "/services/v2/service_types/111/plans" and "filter=past" in self.path: return self.send(200, {"data": PAST_PLANS})
        for i, rows in PAST.items():
            if p == f"/services/v2/service_types/111/plans/{i}/items": return self.send(200, {"data": rows, "included": UNNUMBERED if i == "8001" else []})
        if p == "/services/v2/service_types/111/plans": return self.send(200, {"data": [PLAN]})
        if p == "/services/v2/service_types/111/plans/9001/items": return self.send(200, {"data": ITEMS, "included": INCLUDED})
        self.send(404, {"errors": [{"title": "Not found"}]})
    def send(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass

HTTPServer(("127.0.0.1", 57190), H).serve_forever()
