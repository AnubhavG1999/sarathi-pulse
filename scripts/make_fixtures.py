#!/usr/bin/env python3
"""Generates ALL fixtures (fake data only) under ./fixtures. Run from the repo root: python3 -I scripts/make_fixtures.py"""
import json, os, sqlite3, datetime

T0 = 1_790_000_000
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fixtures")
H = os.path.join(ROOT, "hermes")
V = os.path.join(ROOT, "variants")
for d in (H + "/cron", H + "/notes", H + "/logs", V):
    os.makedirs(d, exist_ok=True)

def w(path, text):
    with open(path, "w") as f:
        f.write(text)

def iso(t, tz=datetime.timezone.utc):
    return datetime.datetime.fromtimestamp(t, tz).isoformat()

DAY = 86400
TODAY0 = T0 - (T0 % DAY)  # UTC midnight of T0

SCHEMA = """CREATE TABLE sessions(
 id TEXT PRIMARY KEY, source TEXT, started_at REAL, ended_at REAL, last_activity_at REAL,
 last_activity_description TEXT, message_count INTEGER, tool_call_count INTEGER, api_call_count INTEGER,
 input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER,
 estimated_cost_usd REAL, actual_cost_usd REAL, model TEXT, parent_session_id TEXT, user_id TEXT, session_key TEXT);
"""
# id, source, started, ended, last, desc, msgs, tools, apis, in, out, cr, cw, est, act, model, parent
rows = [
 ("s-wa-live", "whatsapp", T0-600, None, T0-10, "web_search", 8, 3, 4, 120000, 8000, 300000, 20000, 0.50, 0.60, "claude-sonnet-5-5", None),
 ("s-cli-live", "cli", T0-300, None, T0-5, "starting new turn", 4, 0, 2, 60000, 3000, 100000, 5000, 0.20, None, "claude-sonnet-5-5", None),
 ("s-sub-1", "subagent", T0-200, None, T0-20, "terminal", 3, 2, 3, 30000, 2000, 50000, 0, 0.10, None, "claude-haiku-5-5", "s-wa-live"),
 ("s-sub-2", "subagent", T0-100, None, T0-45, "read_file", 2, 1, 2, 20000, 1000, 20000, 0, 0.05, None, "claude-haiku-5-5", "s-wa-live"),
 ("s-ended", "whatsapp", T0-4000, T0-3000, T0-3000, "", 10, 4, 5, 200000, 12000, 400000, 30000, 1.00, None, "claude-sonnet-5-5", None),
 ("s-d1a", "cron", TODAY0-DAY+3600, TODAY0-DAY+3700, TODAY0-DAY+3700, "", 2, 0, 1, 1000, 500, 0, 0, 1.50, 2.00, "claude-sonnet-5-5", None),
 ("s-d2", "cron", TODAY0-2*DAY+3600, TODAY0-2*DAY+3700, TODAY0-2*DAY+3700, "", 2, 0, 1, 1000, 500, 0, 0, None, None, "claude-sonnet-5-5", None),
 ("s-d3", "whatsapp", TODAY0-3*DAY+7200, TODAY0-3*DAY+7300, TODAY0-3*DAY+7300, "", 5, 1, 2, 5000, 900, 0, 0, 3.00, 2.50, "claude-sonnet-5-5", None),
 ("s-d4a", "cli", TODAY0-4*DAY+7200, TODAY0-4*DAY+7300, TODAY0-4*DAY+7300, "", 5, 1, 2, 5000, 900, 0, 0, 4.25, None, "claude-sonnet-5-5", None),
 ("s-d4b", "cli", TODAY0-4*DAY+9000, TODAY0-4*DAY+9100, TODAY0-4*DAY+9100, "", 1, 0, 1, 10, 10, 0, 0, -5.0, None, "claude-sonnet-5-5", None),
 ("s-d5", "whatsapp", TODAY0-5*DAY+7200, TODAY0-5*DAY+7300, TODAY0-5*DAY+7300, "", 5, 1, 2, 5000, 900, 0, 0, 1.10, 1.05, "claude-sonnet-5-5", None),
 ("s-d6a", "whatsapp", TODAY0-6*DAY+7200, TODAY0-6*DAY+7300, TODAY0-6*DAY+7300, "", 5, 1, 2, 5000, 900, 0, 0, 0.75, None, "claude-sonnet-5-5", None),
 ("s-d6b", "cron", TODAY0-6*DAY+9000, TODAY0-6*DAY+9100, TODAY0-6*DAY+9100, "", 1, 0, 1, 10, 10, 0, 0, None, 0.25, "claude-sonnet-5-5", None),
 ("s-old", "cli", TODAY0-9*DAY, TODAY0-9*DAY+60, TODAY0-9*DAY+60, "", 1, 0, 1, 10, 10, 0, 0, 9.99, None, "claude-sonnet-5-5", None),
]

def sql_val(v):
    return "NULL" if v is None else (repr(v) if isinstance(v, (int, float)) else "'%s'" % v)

lines = [SCHEMA.strip()]
for r in rows:
    id_, src, st, en, la, desc, m, t, a, i, o, cr, cw, est, act, model, parent = r
    vals = [id_, src, st, en, la, desc, m, t, a, i, o, cr, cw, est, act, model, parent, "user-x", "key-" + id_]
    lines.append("INSERT INTO sessions VALUES(%s);" % ",".join(sql_val(v) for v in vals))
sql = "\n".join(lines) + "\n"
w(H + "/state.sql", sql)
w(V + "/state_missing_columns.sql",
  "CREATE TABLE sessions(id TEXT, started_at REAL, last_activity_at REAL);\n"
  "INSERT INTO sessions VALUES('m-1', %d, %d);\n" % (T0-100, T0-30))

db = H + "/state.db"
for ext in ("", "-wal", "-shm"):
    if os.path.exists(db + ext):
        os.remove(db + ext)
con = sqlite3.connect(db)
con.executescript(sql)
con.commit()
con.close()

# cron/jobs.json
def job(name, sched, enabled=True, state="scheduled", nxt=None, last=None, status=None):
    return {"name": name, "schedule": sched, "enabled": enabled, "state": state,
            "next_run_at": iso(nxt) if nxt else None, "last_run_at": iso(last) if last else None, "last_status": status}
jobs = [
    job("heartbeat", "every 3m", nxt=T0+100, last=T0-80, status="ok"),
    job("inbox-sweep", "every 5m", nxt=T0+200, last=T0-100, status="error"),
    job("morning-brief", "0 7 * * *", nxt=T0+3600, last=T0-82800, status="ok"),
    job("one-off-report", "once at 2026-09-21 13:00", state="completed", last=T0-1800, status="error"),
    job("weekly-review", "0 9 * * 1", nxt=T0+90000, last=T0-500000, status="ok"),
    job("paused-job", "0 12 * * *", state="paused", nxt=T0+7200),
    job("disabled-job", "0 13 * * *", enabled=False, nxt=T0+8000),
    job("just-ran", "30 12 * * *", nxt=T0+86000, last=T0-30, status="ok"),
]
w(H + "/cron/jobs.json", json.dumps({"jobs": jobs}, indent=1))
w(V + "/jobs_array.json", json.dumps(jobs[:3], indent=1))
w(V + "/jobs_garbled.json", '{"jobs": [ {"name": "x", ')

w(H + "/processes.json", json.dumps([
    {"command": "/usr/bin/python3 secret.py --x", "started_at": T0-125, "status": "running"}, "rsync", 42, {}]))
w(H + "/notes/pulse.json", json.dumps({"now": "Drafting the weekly summary", "detail": "Collecting this week's notes",
    "started_at": T0-300, "step": "3/7", "eta": "5m", "updated_at": T0-60}))
w(V + "/pulse_stale.json", json.dumps({"now": "Old task", "detail": "stale", "started_at": T0-4000, "updated_at": T0-3000}))
w(V + "/pulse_badstep.json", json.dumps({"now": "Bad step", "step": "9/3", "updated_at": T0-10}))
w(H + "/notes/locked.json", json.dumps(["a", "b", "c"]))
w(V + "/locked_dict.json", json.dumps({"a": 1, "b": 2}))
w(H + "/gateway.pid", '{"pid": 1, "kind": "hermes-gateway", "argv": ["/path/main.py", "gateway", "run", "--external-supervisor"], "start_time": 179635590084, "hermes_home": "/x", "pidns": null}\n')  # PID 1 (launchd) is always alive: harmless fake

def ev(event, t=None):
    d = {"event": event}
    if t is not None:
        d["ts"] = iso(t)
    return json.dumps(d)
log = [ev("init", T0-5000)] + [ev("recall", T0-1000*i) for i in range(1, 5)] + [ev("recall_denied", T0-700),
       ev("recall", TODAY0-3600), "this is not json {{", ev("recall")]
w(H + "/logs/sarathi-graph.log", "\n".join(log) + "\n")

w(V + "/ps_output.txt", """    1 5-01:02:03 /sbin/launchd
 4101       05:02 /usr/local/bin/claude --dangerously-skip-permissions
 4102    01:02:03 node /usr/lib/node_modules/@anthropic-ai/claude-code/cli.js --print
 4103       10:00 /Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper
 4104  3-04:05:06 /usr/bin/python3 -m hermes_cli.main gateway run
 4105       00:30 /Applications/SarathiPulse.app/Contents/MacOS/SarathiPulse
 4106       00:00 ps -axo pid=,etime=,command=
""")
w(V + "/iso_dates.txt", "2026-09-21T14:13:20Z\n2026-09-21T19:43:20+05:30\n2026-09-21T14:13:20.250Z\n2026-09-21T14:13:20.123456+00:00\n")
print("fixtures written to", ROOT)
