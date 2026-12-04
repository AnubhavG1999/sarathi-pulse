#!/usr/bin/env python3
"""Generates ALL fixtures (fake data only) under ./fixtures. Run from the repo root: python3 -I scripts/make_fixtures.py

Three Hermes roots share one tree:
  fixtures/hermes           no billing file (the 1.0.0 UI)
  fixtures/hermes-plan      notes/pulse_billing.json on the subscription
  fixtures/hermes-fallback  notes/pulse_billing.json on the API key after a plan limit
"""
import json, os, sqlite3, datetime

T0 = 1_790_000_000
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fixtures")
H = os.path.join(ROOT, "hermes")
HP = os.path.join(ROOT, "hermes-plan")
HF = os.path.join(ROOT, "hermes-fallback")
V = os.path.join(ROOT, "variants")
os.makedirs(V, exist_ok=True)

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
# Subscription turns carry only Hermes's estimate: the plan root's last two sessions have no actual cost.
plan_rows = rows[:-2] + [r[:13] + ((r[13] if r[13] is not None else r[14]), None) + r[15:] for r in rows[-2:]]

def sql_val(v):
    return "NULL" if v is None else (repr(v) if isinstance(v, (int, float)) else "'%s'" % v)

def sql_for(rs):
    lines = [SCHEMA.strip()]
    for r in rs:
        id_, src, st, en, la, desc, m, t, a, i, o, cr, cw, est, act, model, parent = r
        vals = [id_, src, st, en, la, desc, m, t, a, i, o, cr, cw, est, act, model, parent, "user-x", "key-" + id_]
        lines.append("INSERT INTO sessions VALUES(%s);" % ",".join(sql_val(v) for v in vals))
    return "\n".join(lines) + "\n"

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

def ev(event, t=None):
    d = {"event": event}
    if t is not None:
        d["ts"] = iso(t)
    return json.dumps(d)

AUTO = '{"state": "tool", "label": "Searching files", "tool": "search_files", "since": 1789999800, "updated_at": 1789999990, "sessions": 2}\n'

def build_root(R, rs):
    for d in (R + "/cron", R + "/notes", R + "/logs"):
        os.makedirs(d, exist_ok=True)
    sql = sql_for(rs)
    w(R + "/state.sql", sql)
    db = R + "/state.db"
    for ext in ("", "-wal", "-shm"):
        if os.path.exists(db + ext):
            os.remove(db + ext)
    con = sqlite3.connect(db)
    con.executescript(sql)
    con.commit()
    con.close()
    w(R + "/cron/jobs.json", json.dumps({"jobs": jobs}, indent=1))
    w(R + "/processes.json", json.dumps([
        {"command": "/usr/bin/python3 secret.py --x", "started_at": T0-125, "status": "running"}, "rsync", 42, {}]))
    w(R + "/notes/pulse.json", json.dumps({"now": "Drafting the weekly summary", "detail": "Collecting this week's notes",
        "started_at": T0-300, "step": "3/7", "eta": "5m", "updated_at": T0-60}))
    w(R + "/notes/pulse_auto.json", AUTO)
    w(R + "/notes/locked.json", json.dumps(["a", "b", "c"]))
    w(R + "/gateway.pid", '{"pid": 1, "kind": "hermes-gateway", "argv": ["/path/main.py", "gateway", "run", "--external-supervisor"], "start_time": 179635590084, "hermes_home": "/x", "pidns": null}\n')  # PID 1 (launchd) is always alive: harmless fake
    log = [ev("init", T0-5000)] + [ev("recall", T0-1000*i) for i in range(1, 5)] + [ev("recall_denied", T0-700),
           ev("recall", TODAY0-3600), "this is not json {{", ev("recall")]
    w(R + "/logs/sarathi-graph.log", "\n".join(log) + "\n")
    bf = R + "/notes/pulse_billing.json"
    if os.path.exists(bf):
        os.remove(bf)

build_root(H, rows)
build_root(HP, plan_rows)
build_root(HF, rows)

# --- billing files -------------------------------------------------------------------------------------------
WEEK = 7 * DAY
def win(id_, label, pct, resets, period):
    return {"id": id_, "label": label, "used_percent": pct, "resets_at": iso(resets), "period_seconds": period}

PLAN_WINDOWS = [
    win("session", "Session", 41.0, T0 + 9000, 18000),
    win("week", "Week", 62.0, T0 + 4 * DAY, WEEK),
    win("opus_week", "Opus week", 30.0, T0 + 4 * DAY, WEEK),
]
plan = {"version": 1, "updated_at": iso(T0 - 60), "mode": "subscription", "provider": "anthropic", "label": "Claude subscription",
        "fallback": None, "usage": {"fetched_at": iso(T0 - 160), "windows": PLAN_WINDOWS}}
w(HP + "/notes/pulse_billing.json", json.dumps(plan, indent=1))

fallback = {"version": 1, "updated_at": T0 - 60, "mode": "api_key", "provider": "anthropic", "label": "API key",
            "fallback": {"active": True, "since": T0 - 1800, "until": iso(T0 + 9000), "reason": "five_hour"},
            "usage": {"fetched_at": iso(T0 - 2400), "windows": [
                win("session", "Session", 100.0, T0 + 9000, 18000),
                win("week", "Week", 64.0, T0 + 4 * DAY, WEEK),
                win("opus_week", "Opus week", 31.0, T0 + 4 * DAY, WEEK)]}}
w(HF + "/notes/pulse_billing.json", json.dumps(fallback, indent=1))

# Variants (parsing edge cases).
w(V + "/billing_stale.json", json.dumps(dict(plan, updated_at=iso(T0 - 901))))
w(V + "/billing_email_label.json", json.dumps(dict(plan, label="someone@example.com")))
w(V + "/billing_bad_version.json", json.dumps(dict(plan, version=2)))
w(V + "/billing_garbled.json", '{"version": 1, "mode": "subscription", "usage": {')
w(V + "/billing_reset_window.json", json.dumps(dict(plan, usage={"fetched_at": iso(T0 - 160), "windows": [
    win("session", "Session", 97.0, T0 - 30, 18000), win("week", "Week", 62.0, T0 + 4 * DAY, WEEK)]})))

# Preview-only seed history (v3 SpendLedgerState): the week rising from 0 to 62 over the 3 days before T0 (the current
# week started at T0 - 3 days), plus one 90% sample from the previous week that must not be drawn.
week_start = T0 + 4 * DAY - WEEK
hours = []
h = (week_start // 3600) * 3600 + 3600
last = (T0 // 3600) * 3600 - 3600
while h <= last:
    frac = (h - week_start) / (T0 - week_start)
    # Uneven, plausible rise: busy daytime hours, quiet nights.
    hours.append([float(h), round(min(62.0, 62.0 * frac ** 1.15), 1)])
    h += 3 * 3600
history = {"version": 3, "dayKey": "", "baselineTotal": 0, "lastTotal": 0, "lastSampleAt": 0, "sessions": {}, "days": {},
           "tokenDays": {}, "modeDays": {},
           "planHours": {"week": [[float(week_start - 5 * 3600), 90.0]] + hours},
           "planLastFetch": float(T0 - 3 * 3600)}
w(V + "/plan_history.json", json.dumps(history, indent=1))

# --- shared variants (unchanged from 1.0.0) -------------------------------------------------------------------
w(V + "/state_missing_columns.sql",
  "CREATE TABLE sessions(id TEXT, started_at REAL, last_activity_at REAL);\n"
  "INSERT INTO sessions VALUES('m-1', %d, %d);\n" % (T0-100, T0-30))
w(V + "/jobs_array.json", json.dumps(jobs[:3], indent=1))
w(V + "/jobs_garbled.json", '{"jobs": [ {"name": "x", ')
w(V + "/pulse_stale.json", json.dumps({"now": "Old task", "detail": "stale", "started_at": T0-4000, "updated_at": T0-3000}))
w(V + "/pulse_badstep.json", json.dumps({"now": "Bad step", "step": "9/3", "updated_at": T0-10}))
w(V + "/locked_dict.json", json.dumps({"a": 1, "b": 2}))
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
