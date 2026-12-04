#!/usr/bin/env python3
"""Pulse billing writer: a no-agent Hermes cron script.

Writes ``<root>/notes/pulse_billing.json`` (format: the README section on
``notes/pulse_billing.json``) so the Pulse menu bar app can tell a Claude subscription from an API key without touching credentials.
Pulse only reads that file. This script is the only part that talks to Hermes credential APIs.

Install: copy this file to ``~/.hermes/scripts/``, then register it once:
    hermes cron create "every 5m" --no-agent --script pulse_billing.py --name pulse-billing

Output root: ``PULSE_BILLING_HERMES_HOME`` if set, else ``HERMES_HOME``, else ``~/.hermes``.
Note: ``PULSE_BILLING_HERMES_HOME`` only moves the files this script writes. The Hermes modules
it imports still read their own ``HERMES_HOME`` for config and the credential pool.

Guarantees: never prints, always exits 0, never writes a token, a pool label or
``runtime_api_key`` anywhere, and never writes auth.json itself (``load_pool`` may persist it,
which is Hermes's normal behaviour and an accepted owner decision). Likewise, the pool's
availability check (``_available_entries``, which ``peek`` and ``has_available`` also call) is
documented by Hermes as not read-only: it prunes DEAD manual entries older than 24 hours and
persists auth.json (credential_pool.py:1971-1986, 2025-2030). So a tick can remove an aged-out
dead manual credential from auth.json, exactly as any Hermes process using the pool would.

If anything in a tick raises (a Hermes refactor that breaks an accessor, an import failure),
the writer replaces the previous document with ``mode: "unknown"`` rather than leaving an old
mode on screen until it goes stale: degrade to unknown, never mislead.

----------------------------------------------------------------------------------------------
SOURCE VERIFICATION (read-only reading of ~/.hermes/hermes-agent; paths relative to it)
----------------------------------------------------------------------------------------------
Hermes behaviours this script relies on:

(a) Default pool strategy when ``credential_pool_strategies.anthropic`` is unset:
    ``fill_first``. agent/credential_pool.py:536-543 ``get_pool_strategy(provider)`` reads
    ``credential_pool_strategies`` via ``load_config_readonly`` and returns STRATEGY_FILL_FIRST
    when the section is missing, the key is unset, or the value is not one of the supported
    strategies (fill_first, round_robin, random, least_used; credential_pool.py:119-127).
    The pool stores it at construction (credential_pool.py:962) and
    ``_strategy_pick`` (credential_pool_selection.py:380-386) falls through to ``available[0]``
    for fill_first. So "unset" is treated as fill_first here.

(b) Is ``request_count`` persisted per request? Not per API request: it is incremented per
    pool *selection* (a new runtime, a one-shot run, a rotation) in ``_record_pick``
    (credential_pool_selection.py:388-404). It is persisted immediately only when the pool owns
    its rows (``count and self._store_seen is not None``, selection.py:400-401; ``_store_seen``
    is set in load_pool only when the profile owns the provider, credential_pool.py:2864).
    A borrowed pool keeps the count in memory. So the delta signal (spec step 4) is real but
    coarse (per selection, not per request) and can be a no-op for borrowed pools. It is
    implemented here, guarded so it can only pick an entry that is currently available.

(c) ``model_cooldowns`` encoding: ``dict[str model_id, float epoch_until]``
    (PooledCredential field, credential_pool.py:239). It is keyed by MODEL, not by plan window.
    ``model_cooldown_until(entry, model)`` (credential_pool_model_cooldowns.py:110-120) returns
    the max active epoch; with ``model=None`` ANY active cooldown blocks the entry.
    Plan windows: a 429 naming an account-wide window (``five_hour``, ``seven_day``;
    ACCOUNT_WIDE_PLAN_WINDOWS, cooldowns.py:27) benches the WHOLE credential
    (``last_status="exhausted"``, ``last_error_code=429``, ``last_error_reset_at`` = the unified
    reset; cooldowns.py:33-51, ``_mark_exhausted`` credential_pool.py:1152-1185). A family
    window (``seven_day_opus`` / ``seven_day_sonnet``) or a per-minute 429 is recorded only as a
    model cooldown on the requested model (cooldowns.py:170-215). The window name itself
    (``subscription_window``) lives only in the transient error context and is NOT persisted
    on the entry; ``last_error_reason`` is the provider's error reason string after redaction
    (credential_pool_errors.py:29-56). Consequence: the fallback ``reason`` can only be
    ``five_hour``/``seven_day``/... when that token appears in ``last_error_reason`` or
    ``last_error_message``; otherwise it is derived from the status code (429 -> rate_limit,
    401/403 -> auth) and a model-cooldown-only bench maps to ``rate_limit``.

(d) Is ``--deliver`` needed to keep a no-agent job silent? No. ``_run_no_agent_job``
    (cron/scheduler.py:1450-1494) returns SILENT_MARKER for empty stdout (1490-1492) before any
    delivery decision, and delivery is skipped for that marker regardless of the target
    (scheduler.py:2980-2985, 2991-2992). On exit 0 only stdout is used; stderr is returned only
    with a non-zero exit (cron/scheduler_script.py:546-553). Docs agree:
    website/docs/user-guide/features/cron.md:1103-1106.

(e) Does a no-agent tick create a state.db session? No. ``_prepare_job_prompt`` short-circuits
    no_agent jobs "BEFORE importing run_agent / opening the store" (cron/scheduler.py:2142-2144);
    cron/inbox.py:37-41 refuses ``inbox`` delivery because "a no_agent (script-only) job writes
    no run session"; cron.md:758 says the same. Each tick does write a small run doc
    ("Status: silent (empty output)", scheduler.py:1474,1492), which is cron bookkeeping, not
    a chat session.

Confirmed Hermes accessors used by the adapter:
- Active provider: ``hermes_cli.runtime_provider.resolve_requested_provider()``
  (runtime_provider.py:578-590): config ``model.provider`` (via ``_get_model_config``,
  550-575), then env ``HERMES_INFERENCE_PROVIDER``, else ``"auto"``. Lowercased.
- Config dict: ``hermes_cli.config.load_config_readonly()`` (config.py:1873-1877), used only
  to read ``model.default`` / ``model.model`` (the model the runtime selects with).
- Strategy: ``agent.credential_pool.get_pool_strategy("anthropic")`` (credential_pool.py:536).
- Pool: ``agent.credential_pool.load_pool(provider)`` (credential_pool.py:2803; may persist
  auth.json at 2865-2866). ``CredentialPool.entries()`` (1041), ``has_available(model=)``
  (983), ``next_available_at(model=)`` (1008), ``peek(model=, endpoint_url=)``
  (selection.py:427-436: current entry, else first available; a fresh process has no current
  entry, credential_pool.py:957), ``choose(model=)`` (selection.py:406-413: strategy pick
  among available, no side effects). Per-entry availability has no public accessor; the
  adapter uses ``_available_entries(model=)`` (credential_pool.py:1946-2031, the same call
  ``has_available`` makes, under ``pool._lock``), which returns ``(available, pending)``.
  When that private method is missing or its result is not that 2-tuple of lists, the mode is
  still reported (it comes from the public ``peek``) but no fallback is: the pure
  ``entry_available`` below differs from Hermes (no TTL, no hydration check) and could report
  a fallback that is not happening. The runtime selects with the configured model
  (agent_runtime_helpers.py:885, runtime_provider.py:750), so peek/availability use it too.
- Entry fields (PooledCredential, credential_pool.py:209-240): id, label, auth_type
  ("oauth" | "api_key", 113-114), priority, source, access_token, last_status
  ("ok" | "exhausted" | "dead", 82-88), last_status_at (float epoch), last_error_code,
  last_error_reason, last_error_message, last_error_reset_at, request_count, model_cooldowns.
  ``runtime_api_key`` (288-306) is the token; it never leaves the adapter.
- Usage: ``agent.account_usage.fetch_account_usage(provider, *, base_url=None, api_key=None,
  read_only=False, identity_id=None, on_error=None)`` (account_usage.py:686-731). Fails open
  (returns None, reports the exception to ``on_error``). An explicit ``api_key`` is honoured
  and never rotated/refreshed (account_usage.py:558-581), which is what the one-shot fallback
  fetch uses with the OAuth entry's own token. A non-OAuth token returns a snapshot with
  ``unavailable_reason`` (566-568). ``describe_fetch_error(exc)`` (668-683) gives a
  non-secret one-line cause, used for the log.
  Return shape: ``AccountUsageSnapshot`` (account_usage.py:38-61): provider, source,
  ``fetched_at: datetime`` (UTC), plan, ``windows: tuple[AccountUsageWindow]``, details,
  ``unavailable_reason``. ``AccountUsageWindow`` (26-35): ``label: str``,
  ``used_percent: Optional[float]``, ``reset_at: Optional[datetime]``, detail, scope.
  Anthropic window labels (582-586): five_hour -> "Current session", seven_day ->
  "Current week", seven_day_opus -> "Opus week", seven_day_sonnet -> "Sonnet week". Percent
  field ``used_percent`` comes from ``utilization`` and is ALREADY scaled x100 when <= 1
  (``_usage_windows(fraction=True)``, account_usage.py:282-301, scaling at 295-296).
----------------------------------------------------------------------------------------------
"""
from __future__ import annotations

import contextlib
import io
import json
import math
import os
import re
import sys
import time
from datetime import datetime, timezone
from typing import Any, Callable, Iterable, Optional

# ---------------------------------------------------------------- constants

SCHEMA_VERSION = 1
STATE_VERSION = 1
PROVIDER = "anthropic"
STRATEGY_FILL_FIRST = "fill_first"
SUPPORTED_STRATEGIES = ("fill_first", "round_robin", "random", "least_used")

MODE_SUBSCRIPTION = "subscription"
MODE_API_KEY = "api_key"
MODE_UNKNOWN = "unknown"

AUTH_OAUTH = "oauth"
AUTH_API_KEY = "api_key"
STATUS_EXHAUSTED = "exhausted"
STATUS_DEAD = "dead"

LABEL_SUBSCRIPTION = "Claude subscription"
LABEL_API_KEY = "API key"

# Owner decision: at most one usage fetch every 10 minutes while on the subscription.
FETCH_INTERVAL_S = 600
# A recorded fetch time further than this in the future is treated as clock skew: fetch again.
FUTURE_SKEW_S = 120
MAX_WINDOWS = 6
MAX_LOG_BYTES = 256 * 1024

# Hermes already scales fractional utilization (<= 1) to percent before we see it
# (account_usage.py:295-296). Scaling again would turn a genuine 0.5 % into 50 %, so the
# defensive x100 from the brief is OFF by default. See the report for this deviation.
DEFENSIVE_FRACTION_SCALE = False

FALLBACK_REASONS = ("five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet",
                    "rate_limit", "auth", "other")
# Longest first so "seven_day_opus" is not matched as "seven_day".
_WINDOW_REASON_TOKENS = ("seven_day_opus", "seven_day_sonnet", "seven_day", "five_hour")

# Hermes window label (lowercased) -> (id, display label, period seconds).
KNOWN_WINDOWS = {
    "current session": ("session", "Session", 18000),
    "session": ("session", "Session", 18000),
    "five_hour": ("session", "Session", 18000),
    "current week": ("week", "Week", 604800),
    "week": ("week", "Week", 604800),
    "seven_day": ("week", "Week", 604800),
    "opus week": ("opus_week", "Opus week", 604800),
    "seven_day_opus": ("opus_week", "Opus week", 604800),
    "sonnet week": ("sonnet_week", "Sonnet week", 604800),
    "seven_day_sonnet": ("sonnet_week", "Sonnet week", 604800),
}
WINDOW_ID_RE = re.compile(r"^[a-z0-9_]{1,24}$")

# Fields copied out of a pool entry into plain data. Tokens and the label are never copied.
ENTRY_FIELDS = ("id", "auth_type", "priority", "last_status", "last_status_at",
                "last_error_code", "last_error_reason", "last_error_message",
                "last_error_reset_at", "request_count", "model_cooldowns")


# ---------------------------------------------------------------- small helpers

def _get(obj: Any, name: str, default: Any = None) -> Any:
    """Field from a dict or an object (pool entries are dataclasses; tests use dicts)."""
    if isinstance(obj, dict):
        return obj.get(name, default)
    try:
        return getattr(obj, name, default)
    except Exception:
        return default


def to_epoch(value: Any) -> Optional[float]:
    """Epoch seconds from a number (s or ms), a datetime, or an ISO 8601 string; else None."""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return value.timestamp()
    if isinstance(value, (int, float)):
        v = float(value)
        if not math.isfinite(v):
            return None
        return v / 1000.0 if v > 1e11 else v
    if isinstance(value, str):
        text = value.strip()
        if not text:
            return None
        try:
            return to_epoch(float(text))
        except ValueError:
            pass
        if text.endswith("Z") or text.endswith("z"):
            text = text[:-1] + "+00:00"
        try:
            return to_epoch(datetime.fromisoformat(text))
        except ValueError:
            return None
    return None


def iso(epoch: Optional[float]) -> Optional[str]:
    """ISO 8601 UTC string with a trailing Z (second precision)."""
    if epoch is None:
        return None
    return datetime.fromtimestamp(float(epoch), tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def entry_plain(entry: Any) -> dict:
    """Plain dict of the non-secret fields the decision logic needs (no label, no token)."""
    out = {name: _get(entry, name) for name in ENTRY_FIELDS}
    cooldowns = out.get("model_cooldowns")
    out["model_cooldowns"] = dict(cooldowns) if isinstance(cooldowns, dict) else None
    try:
        out["request_count"] = int(out.get("request_count") or 0)
    except (TypeError, ValueError):
        out["request_count"] = 0
    try:
        out["priority"] = int(out.get("priority") or 0)
    except (TypeError, ValueError):
        out["priority"] = 0
    out["id"] = str(out.get("id") or "")
    out["auth_type"] = str(out.get("auth_type") or "").strip().lower()
    return out


# ---------------------------------------------------------------- pure decision logic

def strategy_from_config(config: Optional[dict], provider: str = PROVIDER) -> str:
    """Mirror of Hermes ``get_pool_strategy`` (credential_pool.py:536-543): unset or
    unsupported values mean fill_first."""
    strategies = config.get("credential_pool_strategies") if isinstance(config, dict) else None
    if not isinstance(strategies, dict):
        return STRATEGY_FILL_FIRST
    value = str(strategies.get(provider, "") or "").strip().lower()
    return value if value in SUPPORTED_STRATEGIES else STRATEGY_FILL_FIRST


def configured_model(config: Optional[dict]) -> Optional[str]:
    """The model the runtime selects with: ``model`` as a string, or ``model.default`` /
    ``model.model`` (mirrors runtime_provider._get_model_config, 550-575, string cases only)."""
    if not isinstance(config, dict):
        return None
    model_cfg = config.get("model")
    if isinstance(model_cfg, str):
        return model_cfg.strip() or None
    if isinstance(model_cfg, dict):
        for key in ("default", "model"):
            value = model_cfg.get(key)
            if isinstance(value, str) and value.strip():
                return value.strip()
            if isinstance(value, dict):
                inner = value.get("model") or value.get("name")
                if isinstance(inner, str) and inner.strip():
                    return inner.strip()
    return None


def model_cooldown_until(entry: Any, model: Optional[str], now: float) -> Optional[float]:
    """Same rule as Hermes (credential_pool_model_cooldowns.py:110-120): without a model any
    active cooldown counts; with one, only that model's."""
    cooldowns = _get(entry, "model_cooldowns") or {}
    if not isinstance(cooldowns, dict):
        return None
    values = cooldowns.values() if not model else (cooldowns.get(model),)
    active = [float(v) for v in values
              if isinstance(v, (int, float)) and not isinstance(v, bool) and v > now]
    return max(active) if active else None


def exhausted_until(entry: Any) -> Optional[float]:
    """Explicit reset time of a credential-wide bench, if any (no TTL guessing)."""
    if _get(entry, "last_status") != STATUS_EXHAUSTED:
        return None
    return to_epoch(_get(entry, "last_error_reset_at"))


def entry_available(entry: Any, now: float, model: Optional[str] = None) -> bool:
    """Pure approximation of per-entry availability, used only to guard the request_count
    override when the pool's own answer is not available (never to report a fallback).
    Hermes's rule (credential_pool.py:1964-2025) also applies a TTL when an exhausted entry has
    no reset time; here such an entry counts as unavailable."""
    status = _get(entry, "last_status")
    if status == STATUS_DEAD:
        return False
    if model_cooldown_until(entry, model, now) is not None:
        return False
    if status == STATUS_EXHAUSTED:
        until = exhausted_until(entry)
        if until is None or now < until:
            return False
    return True


def has_bench_evidence(entry: Any, now: float, model: Optional[str] = None) -> bool:
    """True when an unavailable OAuth entry was actually benched: a credential-wide
    ``exhausted``/``dead`` status, or an active model cooldown. Being "not available" alone is
    no proof of a plan limit: Hermes also skips an OAuth row with an empty ``access_token`` (a
    borrowed row that failed to hydrate, credential_pool.py:2020-2024)."""
    if _get(entry, "last_status") in (STATUS_EXHAUSTED, STATUS_DEAD):
        return True
    return model_cooldown_until(entry, model, now) is not None


def map_reason(entry: Any, now: float, model: Optional[str] = None) -> str:
    """Fallback reason for a benched OAuth entry. Known plan-window names win, then the
    status code. See header note (c): the window name is usually not persisted."""
    text = " ".join(str(_get(entry, f) or "") for f in ("last_error_reason", "last_error_message")).lower()
    for token in _WINDOW_REASON_TOKENS:
        if token in text:
            return token
    status = _get(entry, "last_status")
    code = _get(entry, "last_error_code")
    try:
        code = int(code) if code is not None else None
    except (TypeError, ValueError):
        code = None
    benched = status in (STATUS_EXHAUSTED, STATUS_DEAD)
    if benched and code == 429:
        return "rate_limit"
    if benched and code in (401, 403):
        return "auth"
    if benched and ("rate_limit" in text or "rate limit" in text):
        return "rate_limit"
    if benched and ("auth" in text or "permission" in text):
        return "auth"
    if status == STATUS_DEAD:
        return "auth"
    if model_cooldown_until(entry, model, now) is not None:
        return "rate_limit"
    return "other"


def sanitize_reason(value: Any) -> str:
    value = str(value or "").strip().lower()
    return value if value in FALLBACK_REASONS else "other"


def fallback_info(benched: Any, now: float, model: Optional[str] = None) -> dict:
    """``{active, since, until, reason}`` for a benched OAuth entry (dates as ISO strings)."""
    status = _get(benched, "last_status")
    since = to_epoch(_get(benched, "last_status_at")) if status in (STATUS_EXHAUSTED, STATUS_DEAD) else None
    until = exhausted_until(benched)
    if until is not None and until <= now:
        until = None
    if until is None:
        until = model_cooldown_until(benched, model, now)
    info: dict = {"active": True, "reason": sanitize_reason(map_reason(benched, now, model))}
    if since is not None:
        info["since"] = iso(since)
    if until is not None:
        info["until"] = iso(until)
    return info


def derive_mode(entries: list, picked_id: Optional[str], available_ids: Optional[Iterable[str]],
                prev_counts: Optional[dict], now: float, model: Optional[str] = None) -> dict:
    """Decide the billing mode from plain pool data.

    entries: entry-like objects or dicts (see ENTRY_FIELDS).
    picked_id: what ``pool.peek()`` returned (None if nothing is available).
    available_ids: ids the pool reports as available, or None when the pool could not say
        (private API missing or changed shape). With None the mode is still derived, but no
        fallback is ever reported, and ``entry_available`` only guards the override below.
    prev_counts: ``{entry_id: request_count}`` from the last tick (or None).

    Returns ``{"mode", "serving_id", "fallback", "counts", "override"}``.
    """
    plain = [entry_plain(e) for e in entries]
    by_id = {e["id"]: e for e in plain if e["id"]}
    pool_knows = available_ids is not None
    if pool_knows:
        avail = {str(i) for i in available_ids}
    else:
        avail = {e["id"] for e in plain if entry_available(e, now, model)}
    counts = {e["id"]: e["request_count"] for e in plain if e["id"]}

    serving_id = picked_id if picked_id in by_id else None
    override = False
    # Step 4: exactly one entry's request_count grew since the last tick -> it served the
    # interval. Only trusted when that entry is still available now.
    if isinstance(prev_counts, dict) and prev_counts:
        grown = [eid for eid, c in counts.items()
                 if isinstance(prev_counts.get(eid), int) and c > prev_counts[eid]]
        if len(grown) == 1 and grown[0] in avail and grown[0] != serving_id:
            serving_id = grown[0]
            override = True

    result = {"mode": MODE_UNKNOWN, "serving_id": serving_id, "fallback": None,
              "counts": counts, "override": override}
    if serving_id is None:
        return result
    serving = by_id[serving_id]
    auth = serving["auth_type"]
    if auth == AUTH_OAUTH:
        result["mode"] = MODE_SUBSCRIPTION
    elif auth == AUTH_API_KEY:
        result["mode"] = MODE_API_KEY
        # A fallback needs the pool's own availability answer AND evidence of a bench on the
        # OAuth entry; otherwise it is plain API-key use (no amber "plan limit" claim).
        benched = [e for e in plain
                   if e["auth_type"] == AUTH_OAUTH and e["priority"] < serving["priority"]
                   and e["id"] not in avail and has_bench_evidence(e, now, model)] if pool_knows else []
        if benched:
            first = min(benched, key=lambda e: e["priority"])
            result["fallback"] = fallback_info(first, now, model)
            result["benched_id"] = first["id"]
    return result


def _slug(label: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "_", label.strip().lower()).strip("_")
    return slug[:24].rstrip("_")


def _clean_label(label: str, limit: int = 24) -> str:
    text = re.sub(r"[\x00-\x1f\x7f]+", " ", str(label or "")).strip()
    return text[:limit]


def normalize_windows(windows: Iterable[Any], scale_fraction: bool = DEFENSIVE_FRACTION_SCALE) -> list:
    """Map Hermes ``AccountUsageWindow``-like items to contract windows (spec 1.1)."""
    out: list = []
    seen: set = set()
    for w in windows or ():
        label = str(_get(w, "label") or "").strip()
        if not label:
            continue
        known = KNOWN_WINDOWS.get(label.lower())
        if known:
            wid, display, period = known
        else:
            wid, display, period = _slug(label), _clean_label(label), None
        if not wid or not WINDOW_ID_RE.match(wid) or wid in seen:
            continue
        raw = _get(w, "used_percent")
        if isinstance(raw, bool) or not isinstance(raw, (int, float)):
            continue
        pct = float(raw)
        if not math.isfinite(pct):
            continue
        if scale_fraction and 0 < pct <= 1:
            pct *= 100.0
        pct = min(100.0, max(0.0, pct))
        item: dict = {"id": wid, "label": display or wid, "used_percent": round(pct, 2)}
        reset = to_epoch(_get(w, "reset_at", _get(w, "resets_at")))
        if reset is not None:
            item["resets_at"] = iso(reset)
        if period:
            item["period_seconds"] = period
        out.append(item)
        seen.add(wid)
        if len(out) >= MAX_WINDOWS:
            break
    return out


def usage_block_from_snapshot(snapshot: Any, now: float) -> Optional[dict]:
    """A contract ``usage`` block, or None when the snapshot is missing, says
    ``unavailable_reason``, or has no usable window (caller keeps the previous block)."""
    if snapshot is None or _get(snapshot, "unavailable_reason"):
        return None
    windows = normalize_windows(_get(snapshot, "windows") or ())
    if not windows:
        return None
    fetched = to_epoch(_get(snapshot, "fetched_at"))
    return {"fetched_at": iso(fetched if fetched is not None else now), "windows": windows}


def fetch_due(state: dict, now: float, interval: float = FETCH_INTERVAL_S) -> bool:
    last = state.get("last_fetch_at")
    if not isinstance(last, (int, float)) or isinstance(last, bool):
        return True
    if last - now > FUTURE_SKEW_S:
        return True
    return now - last >= interval


def plan_fetch(mode: str, fallback: Optional[dict], state: dict, now: float) -> Optional[str]:
    """What to fetch this tick: ``"subscription"``, ``"fallback_once"`` or None."""
    if mode == MODE_SUBSCRIPTION:
        return "subscription" if fetch_due(state, now) else None
    if mode == MODE_API_KEY and fallback and fallback.get("active"):
        return None if state.get("fallback_fetch_done") else "fallback_once"
    return None


def build_document(mode: str, now: float, fallback: Optional[dict], usage: Optional[dict],
                   provider_known: bool) -> dict:
    doc: dict = {"version": SCHEMA_VERSION, "updated_at": iso(now), "mode": mode}
    if provider_known:
        doc["provider"] = PROVIDER
    if mode == MODE_SUBSCRIPTION:
        doc["label"] = LABEL_SUBSCRIPTION
    elif mode == MODE_API_KEY:
        doc["label"] = LABEL_API_KEY
    doc["fallback"] = fallback if (mode == MODE_API_KEY and fallback) else None
    doc["usage"] = usage if mode in (MODE_SUBSCRIPTION, MODE_API_KEY) else None
    return doc


def empty_state() -> dict:
    return {"version": STATE_VERSION, "counts": {}, "last_fetch_at": None,
            "fallback_fetch_done": False, "fallback_since": None, "usage": None}


def tick(adapter: Any, state: dict, now: float, log: Callable[[str], None]) -> tuple:
    """One cron tick over an adapter (HermesAdapter in production, a stub in tests).
    Returns ``(document, new_state)``. Exceptions from the adapter's pool/config calls
    propagate; usage-fetch failures are handled here and keep the last usage block."""
    state = {**empty_state(), **(state or {})}
    provider = str(adapter.active_provider() or "").strip().lower()
    if provider != PROVIDER:
        return build_document(MODE_UNKNOWN, now, None, None, provider_known=False), state
    strategy = str(adapter.pool_strategy(PROVIDER) or STRATEGY_FILL_FIRST).strip().lower()
    if strategy != STRATEGY_FILL_FIRST:
        return build_document(MODE_UNKNOWN, now, None, None, provider_known=True), state

    model = adapter.configured_model()
    view = adapter.pool_view(PROVIDER, model)
    decision = derive_mode(view.get("entries") or [], view.get("picked_id"),
                           view.get("available_ids"), state.get("counts"), now, model)
    state["counts"] = decision["counts"]
    mode, fallback = decision["mode"], decision["fallback"]

    if mode == MODE_SUBSCRIPTION:
        # Episode over: the next fallback may fetch once again.
        state["fallback_fetch_done"] = False
        state["fallback_since"] = None

    action = plan_fetch(mode, fallback, state, now)
    if action:
        state["last_fetch_at"] = now
        if action == "fallback_once":
            state["fallback_fetch_done"] = True
            state["fallback_since"] = (fallback or {}).get("since")
        # Always an explicit entry: the serving OAuth entry on the subscription (the account peek()
        # reported), the benched OAuth entry for the one-shot fallback fetch. Never Hermes's
        # ambient token resolution, which can pick a different account (env, first available
        # pool entry, ~/.claude/.credentials.json).
        entry_id = decision.get("benched_id") if action == "fallback_once" else decision.get("serving_id")
        snapshot = None
        if not entry_id:
            log("fetch_usage: no OAuth entry id, skipped")
        else:
            try:
                snapshot = adapter.fetch_usage(entry_id=entry_id)
            except Exception as exc:  # adapter is fail-open already; belt and braces
                log(f"fetch_usage: {type(exc).__name__}")
        block = usage_block_from_snapshot(snapshot, now)
        if block is not None:
            state["usage"] = block
        elif snapshot is not None and _get(snapshot, "unavailable_reason"):
            log("fetch_usage: unavailable_reason set, kept previous usage")
        elif snapshot is not None:
            log("fetch_usage: no usable windows, kept previous usage")

    usage = state.get("usage") if mode in (MODE_SUBSCRIPTION, MODE_API_KEY) else None
    return build_document(mode, now, fallback, usage, provider_known=True), state


# ---------------------------------------------------------------- file IO

def output_root(env: Optional[dict] = None) -> str:
    env = os.environ if env is None else env
    root = env.get("PULSE_BILLING_HERMES_HOME") or env.get("HERMES_HOME") or "~/.hermes"
    return os.path.abspath(os.path.expanduser(root))


def paths(root: str) -> dict:
    return {
        "out": os.path.join(root, "notes", "pulse_billing.json"),
        "tmp": os.path.join(root, "notes", ".pulse_billing.json.tmp"),
        "state": os.path.join(root, "cache", "pulse_billing_state.json"),
        "log": os.path.join(root, "logs", "pulse_billing.log"),
    }


def atomic_write_json(path: str, data: dict, mode: int, tmp: Optional[str] = None) -> None:
    directory = os.path.dirname(path)
    os.makedirs(directory, exist_ok=True)
    tmp = tmp or os.path.join(directory, "." + os.path.basename(path) + ".tmp")
    payload = json.dumps(data, separators=(",", ":"), sort_keys=False, allow_nan=False)
    try:
        # Never follow a planted symlink at the tmp path: remove whatever is there (unlink acts on
        # the link itself), then create exclusively without following links.
        with contextlib.suppress(FileNotFoundError):
            os.unlink(tmp)
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(payload)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(tmp)


def load_state(path: str) -> dict:
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return empty_state()
    if not isinstance(data, dict) or data.get("version") != STATE_VERSION:
        return empty_state()
    state = empty_state()
    counts = data.get("counts")
    if isinstance(counts, dict):
        state["counts"] = {str(k): int(v) for k, v in counts.items()
                           if isinstance(v, int) and not isinstance(v, bool)}
    for key in ("last_fetch_at",):
        if isinstance(data.get(key), (int, float)) and not isinstance(data.get(key), bool):
            state[key] = float(data[key])
    state["fallback_fetch_done"] = bool(data.get("fallback_fetch_done"))
    if isinstance(data.get("fallback_since"), str):
        state["fallback_since"] = data["fallback_since"]
    if isinstance(data.get("usage"), dict) and isinstance(data["usage"].get("windows"), list):
        state["usage"] = data["usage"]
    return state


def make_logger(path: str, clock: Callable[[], float] = time.time) -> Callable[[str], None]:
    """One line per failure. Callers pass fixed text plus exception class names or
    ``describe_fetch_error`` output only: never tokens, labels or free-form exception text."""
    def log(message: str) -> None:
        try:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with contextlib.suppress(OSError):
                if os.path.getsize(path) > MAX_LOG_BYTES:
                    os.replace(path, path + ".1")
            line = re.sub(r"[\r\n]+", " ", str(message))[:300]
            # O_NOFOLLOW: a symlink planted at the log path makes the write fail, not redirect.
            fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o600)
            with os.fdopen(fd, "a", encoding="utf-8") as fh:
                fh.write(f"{iso(clock())} {line}\n")
        except Exception:
            pass
    return log


# ---------------------------------------------------------------- Hermes adapter (thin)

def _ensure_hermes_importable() -> None:
    try:
        import agent.credential_pool  # noqa: F401
        return
    except Exception:
        pass
    home = os.environ.get("HERMES_HOME") or "~/.hermes"
    for candidate in (os.path.join(home, "hermes-agent"), "~/.hermes/hermes-agent"):
        path = os.path.abspath(os.path.expanduser(candidate))
        if os.path.isdir(path) and path not in sys.path:
            sys.path.insert(0, path)


def available_ids_from_pool(pool: Any, model: Optional[str], log: Callable[[str], None]) -> Optional[list]:
    """Ids the pool itself reports as available, via the private ``_available_entries``
    (see header). None, logged as ``available_entries: unavailable``, when the method or the
    lock is missing, it raises, or it does not return the documented ``(list, list)`` tuple:
    the caller then reports no fallback rather than guessing."""
    finder = getattr(pool, "_available_entries", None)
    lock = getattr(pool, "_lock", None)
    if not callable(finder) or lock is None:
        log("available_entries: unavailable")
        return None
    try:
        with lock:
            result = finder(model=model)
        if not (isinstance(result, tuple) and len(result) == 2 and isinstance(result[0], list)):
            log("available_entries: unavailable")
            return None
        ids = [getattr(e, "id", None) for e in result[0]]
        if not all(isinstance(i, str) and i for i in ids):
            log("available_entries: unavailable")
            return None
        return ids
    except Exception as exc:
        log(f"available_entries: {type(exc).__name__}")
        return None


def oauth_token_for(entries: Iterable[Any], entry_id: Optional[str]) -> str:
    """The token of the OAuth entry with this id, or "" (no such entry, not OAuth, empty)."""
    if not entry_id:
        return ""
    entry = next((e for e in entries or () if _get(e, "id") == entry_id), None)
    if entry is None or str(_get(entry, "auth_type") or "").strip().lower() != AUTH_OAUTH:
        return ""
    return str(_get(entry, "runtime_api_key") or "").strip()


class HermesAdapter:
    """Everything that touches Hermes. Lazy imports; tokens stay inside this object.
    ``_load_pool`` and ``_usage_api`` are the only import points (tests override them)."""

    def __init__(self, log: Callable[[str], None]):
        self._log = log
        self._pool = None
        _ensure_hermes_importable()

    def _load_pool(self, provider: str) -> Any:
        from agent.credential_pool import load_pool
        return load_pool(provider)

    def _usage_api(self) -> tuple:
        from agent.account_usage import describe_fetch_error, fetch_account_usage
        return fetch_account_usage, describe_fetch_error

    def _config(self) -> dict:
        from hermes_cli.config import load_config_readonly
        cfg = load_config_readonly()
        return cfg if isinstance(cfg, dict) else {}

    def active_provider(self) -> str:
        from hermes_cli.runtime_provider import resolve_requested_provider
        return resolve_requested_provider() or ""

    def pool_strategy(self, provider: str) -> str:
        from agent.credential_pool import get_pool_strategy
        return get_pool_strategy(provider)

    def configured_model(self) -> Optional[str]:
        return configured_model(self._config())

    def pool_view(self, provider: str, model: Optional[str]) -> dict:
        pool = self._load_pool(provider)
        self._pool = pool
        entries = pool.entries()
        picked = pool.peek(model=model)
        available_ids = available_ids_from_pool(pool, model, self._log)
        return {"entries": [entry_plain(e) for e in entries],
                "picked_id": getattr(picked, "id", None) if picked is not None else None,
                "available_ids": available_ids}

    def fetch_usage(self, entry_id: Optional[str] = None) -> Any:
        """Usage for one explicit OAuth entry's own token. Hermes honours an explicit
        ``api_key`` as is (account_usage.py:558-581), so the windows belong to that account."""
        token = oauth_token_for(self._pool.entries() if self._pool is not None else (), entry_id)
        if not token:
            self._log("fetch_usage: entry has no usable OAuth token, skipped")
            return None
        fetch_account_usage, describe_fetch_error = self._usage_api()

        def on_error(exc: BaseException) -> None:
            try:
                cause = describe_fetch_error(exc)
            except Exception:
                cause = type(exc).__name__
            self._log(f"fetch_usage: {cause}")

        return fetch_account_usage(PROVIDER, api_key=token, on_error=on_error)


# ---------------------------------------------------------------- entry point

def run(root: str, adapter_factory: Callable[[Callable[[str], None]], Any],
        now: Optional[float] = None) -> int:
    """Run one tick against *root*. Never raises, always returns 0."""
    p = paths(root)
    log = make_logger(p["log"])
    try:
        now = time.time() if now is None else float(now)
        state = load_state(p["state"])
        adapter = adapter_factory(log)
        doc, new_state = tick(adapter, state, now, log)
        atomic_write_json(p["out"], doc, 0o644, tmp=p["tmp"])
        try:
            atomic_write_json(p["state"], new_state, 0o600)
        except Exception as exc:
            log(f"state_write: {type(exc).__name__}")
    except Exception as exc:
        log(f"tick: {type(exc).__name__}")
        # Degrade to unknown, never mislead: the previous document (say "subscription, 62%" or
        # "on API key") must not stay on screen for up to 15 minutes after the writer lost track.
        # One attempt; the state file is left alone so cadence and episode tracking survive.
        try:
            stamp = time.time() if now is None else float(now)
            atomic_write_json(p["out"], build_document(MODE_UNKNOWN, stamp, None, None, provider_known=False),
                              0o644, tmp=p["tmp"])
        except Exception as exc2:
            log(f"unknown_write: {type(exc2).__name__}")
    return 0


def main(argv: Optional[list] = None, env: Optional[dict] = None,
         adapter_factory: Optional[Callable] = None) -> int:
    sink = io.StringIO()
    try:
        import logging
        logging.getLogger().addHandler(logging.NullHandler())  # Hermes logs never reach stderr
        with contextlib.redirect_stdout(sink), contextlib.redirect_stderr(sink):
            run(output_root(env), adapter_factory or HermesAdapter)
    except BaseException:  # noqa: BLE001 (a cron alert is worse than a missed tick)
        pass
    return 0


if __name__ == "__main__":
    main()
    sys.exit(0)
