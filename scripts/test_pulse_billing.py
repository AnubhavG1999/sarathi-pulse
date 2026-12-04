"""Unit tests for pulse_billing.py. Synthetic pool entries and stub adapters only: no Hermes.

Run from the repo root: python3 -m unittest scripts/test_pulse_billing.py
"""
from __future__ import annotations

import contextlib
import io
import json
import math
import os
import re
import stat
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pulse_billing as pb  # noqa: E402

NOW = 1_796_400_000.0  # 2026-12-04 (UTC)
EMAIL = "someone.private@example.com"
SECRET = "sk-ant-oat01-SECRET-TOKEN-VALUE"
API_SECRET = "sk-ant-api03-SECRET-KEY-VALUE"


def oauth(**kw):
    base = dict(id="oa1111", label=EMAIL, auth_type="oauth", priority=0, source="claude_code",
                access_token=SECRET, runtime_api_key=SECRET, last_status=None, last_status_at=None,
                last_error_code=None, last_error_reason=None, last_error_message=None,
                last_error_reset_at=None, request_count=10, model_cooldowns=None)
    base.update(kw)
    return base


def apikey(**kw):
    base = dict(id="ak2222", label="work key " + EMAIL, auth_type="api_key", priority=1,
                source="manual", access_token=API_SECRET, runtime_api_key=API_SECRET,
                last_status="ok", last_status_at=None, last_error_code=None,
                last_error_reason=None, last_error_message=None, last_error_reset_at=None,
                request_count=3, model_cooldowns=None)
    base.update(kw)
    return base


def benched_oauth(reason="five_hour window rejected", code=429, since=NOW - 1800, until=NOW + 9000):
    return oauth(last_status="exhausted", last_status_at=since, last_error_code=code,
                 last_error_reason=reason, last_error_reset_at=until)


def window(label, pct, reset=NOW + 3600):
    return SimpleNamespace(label=label, used_percent=pct,
                           reset_at=datetime.fromtimestamp(reset, tz=timezone.utc),
                           detail=None, scope="account")


def snapshot(windows=None, unavailable=None, fetched=NOW - 5):
    if windows is None:
        windows = [window("Current session", 41.0, NOW + 9000), window("Current week", 9.0, NOW + 4 * 86400)]
    return SimpleNamespace(provider="anthropic", source="oauth_usage_api",
                           fetched_at=datetime.fromtimestamp(fetched, tz=timezone.utc),
                           windows=tuple(windows), details=(), unavailable_reason=unavailable)


AUTO = object()


class StubAdapter:
    """Mimics HermesAdapter over synthetic data. Keeps raw entries (with labels/tokens) to
    prove the pure layer never copies them. ``available_ids`` defaults to what the pool would
    report for plain field states at NOW; pass None to mimic a pool whose private
    availability API is missing or changed shape."""

    def __init__(self, entries, picked_id=None, provider="anthropic", strategy="fill_first",
                 model=None, available_ids=AUTO, snapshots=None, raise_in=None):
        if available_ids is AUTO:
            available_ids = [e["id"] for e in entries if pb.entry_available(e, NOW, model)]
        self.entries = entries
        self.picked_id = picked_id
        self.provider = provider
        self.strategy = strategy
        self.model = model
        self.available_ids = available_ids
        self.snapshots = list(snapshots or [])
        self.raise_in = raise_in
        self.fetch_calls = []

    def _maybe_raise(self, where):
        if self.raise_in == where:
            raise RuntimeError("boom " + SECRET + " " + EMAIL)

    def active_provider(self):
        self._maybe_raise("provider")
        return self.provider

    def pool_strategy(self, provider):
        self._maybe_raise("strategy")
        return self.strategy

    def configured_model(self):
        return self.model

    def pool_view(self, provider, model):
        self._maybe_raise("pool")
        return {"entries": [pb.entry_plain(e) for e in self.entries], "picked_id": self.picked_id,
                "available_ids": self.available_ids}

    def fetch_usage(self, entry_id=None):
        self.fetch_calls.append(entry_id)
        self._maybe_raise("fetch")
        return self.snapshots.pop(0) if self.snapshots else None


def run_tick(adapter, state=None, now=NOW):
    logs = []
    doc, new_state = pb.tick(adapter, state or pb.empty_state(), now, logs.append)
    return doc, new_state, logs


# ------------------------------------------------------------------ mode derivation

class ModeDerivationTests(unittest.TestCase):
    def test_oauth_available_is_subscription(self):
        a = StubAdapter([oauth(), apikey()], picked_id="oa1111", snapshots=[snapshot()])
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "subscription")
        self.assertEqual(doc["label"], "Claude subscription")
        self.assertEqual(doc["provider"], "anthropic")
        self.assertIsNone(doc["fallback"])

    def test_oauth_benched_with_api_key_is_fallback(self):
        a = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222")
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "api_key")
        self.assertEqual(doc["label"], "API key")
        fb = doc["fallback"]
        self.assertTrue(fb["active"])
        self.assertEqual(fb["reason"], "five_hour")
        self.assertEqual(pb.to_epoch(fb["since"]), NOW - 1800)
        self.assertEqual(pb.to_epoch(fb["until"]), NOW + 9000)

    def test_unavailable_oauth_without_bench_evidence_is_not_a_fallback(self):
        # Review item 3: an unhydrated borrowed OAuth row (empty access_token) is skipped by the
        # pool, but nothing says it hit a plan limit: plain API key, no amber fallback.
        a = StubAdapter([oauth(access_token="", runtime_api_key=""), apikey()], picked_id="ak2222",
                        available_ids=["ak2222"])
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "api_key")
        self.assertIsNone(doc["fallback"])
        self.assertEqual(a.fetch_calls, [])

    def test_model_cooldown_is_bench_evidence(self):
        cooled = oauth(model_cooldowns={"claude-x": NOW + 600})
        a = StubAdapter([cooled, apikey()], picked_id="ak2222", model="claude-x")
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["fallback"]["reason"], "rate_limit")
        self.assertEqual(pb.to_epoch(doc["fallback"]["until"]), NOW + 600)

    def test_dead_and_exhausted_are_bench_evidence(self):
        self.assertTrue(pb.has_bench_evidence(oauth(last_status="dead"), NOW))
        self.assertTrue(pb.has_bench_evidence(benched_oauth(), NOW))
        self.assertFalse(pb.has_bench_evidence(oauth(), NOW))
        self.assertFalse(pb.has_bench_evidence(oauth(model_cooldowns={"m": NOW - 1}), NOW))

    def test_no_pool_availability_answer_keeps_mode_but_no_fallback(self):
        # Review item 2: private API missing or reshaped -> mode from peek, never a fallback.
        a = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222", available_ids=None)
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "api_key")
        self.assertIsNone(doc["fallback"])
        self.assertEqual(a.fetch_calls, [])
        r = pb.derive_mode([benched_oauth(), apikey()], "ak2222", None, None, NOW)
        self.assertIsNone(r["fallback"])
        self.assertNotIn("benched_id", r)
        sub = StubAdapter([oauth()], picked_id="oa1111", available_ids=None, snapshots=[snapshot()])
        self.assertEqual(run_tick(sub)[0]["mode"], "subscription")

    def test_api_key_without_benched_oauth_has_no_fallback(self):
        a = StubAdapter([apikey(priority=0)], picked_id="ak2222")
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "api_key")
        self.assertIsNone(doc["fallback"])

    def test_oauth_with_higher_priority_number_is_not_a_fallback(self):
        a = StubAdapter([apikey(priority=0), benched_oauth() | {"priority": 5}], picked_id="ak2222")
        doc, _, _ = run_tick(a)
        self.assertIsNone(doc["fallback"])

    def test_none_available_is_unknown(self):
        a = StubAdapter([benched_oauth(), apikey(last_status="exhausted", last_error_code=429,
                                                 last_error_reset_at=NOW + 60)], picked_id=None)
        doc, _, _ = run_tick(a, state={**pb.empty_state(), "usage": {"fetched_at": pb.iso(NOW), "windows": []}})
        self.assertEqual(doc["mode"], "unknown")
        self.assertIsNone(doc["usage"])
        self.assertNotIn("label", doc)

    def test_non_fill_first_strategy_is_unknown(self):
        for strategy in ("least_used", "random", "round_robin"):
            a = StubAdapter([oauth()], picked_id="oa1111", strategy=strategy)
            doc, _, _ = run_tick(a)
            self.assertEqual(doc["mode"], "unknown", strategy)
            self.assertEqual(a.fetch_calls, [])

    def test_strategy_default_when_unset_is_fill_first(self):
        self.assertEqual(pb.strategy_from_config({}), "fill_first")
        self.assertEqual(pb.strategy_from_config({"credential_pool_strategies": {}}), "fill_first")
        self.assertEqual(pb.strategy_from_config({"credential_pool_strategies": {"anthropic": "bogus"}}), "fill_first")
        self.assertEqual(pb.strategy_from_config({"credential_pool_strategies": {"anthropic": " Least_Used "}}), "least_used")
        self.assertEqual(pb.strategy_from_config(None), "fill_first")

    def test_provider_not_anthropic_is_unknown(self):
        a = StubAdapter([oauth()], picked_id="oa1111", provider="custom:my-company")
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "unknown")
        self.assertNotIn("provider", doc)
        self.assertIsNone(doc["usage"])
        self.assertEqual(a.fetch_calls, [])

    def test_other_auth_type_is_unknown(self):
        a = StubAdapter([oauth(auth_type="weird")], picked_id="oa1111")
        doc, _, _ = run_tick(a)
        self.assertEqual(doc["mode"], "unknown")

    def test_model_scoped_cooldown_counts_only_for_that_model(self):
        cooled = oauth(model_cooldowns={"claude-opus-x": NOW + 3600})
        self.assertFalse(pb.entry_available(cooled, NOW, None))
        self.assertFalse(pb.entry_available(cooled, NOW, "claude-opus-x"))
        self.assertTrue(pb.entry_available(cooled, NOW, "claude-sonnet-x"))
        expired = oauth(model_cooldowns={"claude-opus-x": NOW - 1})
        self.assertTrue(pb.entry_available(expired, NOW, None))

    def test_configured_model_shapes(self):
        self.assertEqual(pb.configured_model({"model": "m1"}), "m1")
        self.assertEqual(pb.configured_model({"model": {"default": "m2", "provider": "anthropic"}}), "m2")
        self.assertEqual(pb.configured_model({"model": {"model": "m3"}}), "m3")
        self.assertIsNone(pb.configured_model({}))


class ReasonMappingTests(unittest.TestCase):
    def reason(self, **kw):
        return pb.map_reason(oauth(**kw), NOW)

    def test_window_tokens(self):
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=429,
                                     last_error_reason="five_hour"), "five_hour")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=429,
                                     last_error_message="seven_day limit reached"), "seven_day")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=429,
                                     last_error_reason="seven_day_opus"), "seven_day_opus")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=429,
                                     last_error_reason="SEVEN_DAY_SONNET"), "seven_day_sonnet")

    def test_status_codes(self):
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=429,
                                     last_error_reason="rate_limit_error"), "rate_limit")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=401), "auth")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=403), "auth")
        self.assertEqual(self.reason(last_status="dead", last_error_code=None), "auth")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=500), "other")
        self.assertEqual(self.reason(last_status="exhausted", last_error_code=402,
                                     last_error_reason="billing"), "other")

    def test_model_cooldown_only_is_rate_limit(self):
        self.assertEqual(self.reason(model_cooldowns={"m": NOW + 60}), "rate_limit")

    def test_until_from_model_cooldown(self):
        e = oauth(model_cooldowns={"a": NOW + 100, "b": NOW + 500})
        info = pb.fallback_info(e, NOW)
        self.assertEqual(pb.to_epoch(info["until"]), NOW + 500)
        self.assertNotIn("since", info)

    def test_sanitize_reason(self):
        self.assertEqual(pb.sanitize_reason("nonsense"), "other")
        self.assertEqual(pb.sanitize_reason("Auth"), "auth")


class RequestCountOverrideTests(unittest.TestCase):
    def test_single_grown_entry_overrides_peek(self):
        prev = {"oa1111": 10, "ak2222": 3}
        r = pb.derive_mode([oauth(), apikey(request_count=4)], "oa1111", None, prev, NOW)
        self.assertTrue(r["override"])
        self.assertEqual(r["serving_id"], "ak2222")
        self.assertEqual(r["mode"], "api_key")
        self.assertEqual(r["counts"], {"oa1111": 10, "ak2222": 4})

    def test_two_grown_entries_do_not_override(self):
        prev = {"oa1111": 9, "ak2222": 3}
        r = pb.derive_mode([oauth(), apikey(request_count=4)], "oa1111", None, prev, NOW)
        self.assertFalse(r["override"])
        self.assertEqual(r["mode"], "subscription")

    def test_grown_but_unavailable_entry_does_not_override(self):
        prev = {"oa1111": 9, "ak2222": 3}
        r = pb.derive_mode([benched_oauth(), apikey()], "ak2222", None, prev, NOW)
        self.assertFalse(r["override"])
        self.assertEqual(r["mode"], "api_key")

    def test_no_previous_counts_is_noop(self):
        r = pb.derive_mode([oauth(), apikey(request_count=99)], "oa1111", None, {}, NOW)
        self.assertFalse(r["override"])
        self.assertEqual(r["mode"], "subscription")

    def test_counts_are_persisted_in_state(self):
        a = StubAdapter([oauth(), apikey()], picked_id="oa1111", snapshots=[snapshot()])
        _, state, _ = run_tick(a)
        self.assertEqual(state["counts"], {"oa1111": 10, "ak2222": 3})


# ------------------------------------------------------------------ usage

class UsageTests(unittest.TestCase):
    def test_windows_mapped_and_shaped(self):
        ws = pb.normalize_windows([window("Current session", 41.0), window("Current week", 9.0),
                                   window("Opus week", 30), window("Sonnet week", 5),
                                   window("Extra Thing / Beta", 12)])
        ids = [w["id"] for w in ws]
        self.assertEqual(ids, ["session", "week", "opus_week", "sonnet_week", "extra_thing_beta"])
        self.assertEqual(ws[0]["period_seconds"], 18000)
        self.assertEqual(ws[1]["period_seconds"], 604800)
        self.assertEqual(ws[2]["period_seconds"], 604800)
        self.assertNotIn("period_seconds", ws[4])
        self.assertEqual(ws[0]["label"], "Session")
        for w in ws:
            self.assertRegex(w["id"], r"^[a-z0-9_]{1,24}$")

    def test_clamp_drop_and_cap(self):
        ws = pb.normalize_windows([window("Current session", 140), window("Current week", -3),
                                   window("Opus week", float("nan")), window("Sonnet week", None)])
        self.assertEqual([(w["id"], w["used_percent"]) for w in ws], [("session", 100.0), ("week", 0.0)])
        many = [window(f"Window {i}", i) for i in range(10)]
        self.assertEqual(len(pb.normalize_windows(many)), 6)
        long = pb.normalize_windows([window("A very long window label that keeps going", 1.5)])
        self.assertLessEqual(len(long[0]["id"]), 24)

    def test_fraction_scaling(self):
        # Hermes already scales (account_usage.py:295-296), so no double scaling by default.
        ws = pb.normalize_windows([window("Current session", 0.5)])
        self.assertEqual(ws[0]["used_percent"], 0.5)
        ws = pb.normalize_windows([window("Current session", 0.5)], scale_fraction=True)
        self.assertEqual(ws[0]["used_percent"], 50.0)
        ws = pb.normalize_windows([window("Current session", 0.0)], scale_fraction=True)
        self.assertEqual(ws[0]["used_percent"], 0.0)

    def test_duplicate_ids_dropped(self):
        ws = pb.normalize_windows([window("Current session", 10), window("five_hour", 20)])
        self.assertEqual(len(ws), 1)

    def test_usage_stored_on_success(self):
        a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot()])
        doc, state, _ = run_tick(a)
        self.assertEqual(a.fetch_calls, ["oa1111"])  # subscription: the serving entry, explicitly
        self.assertEqual([w["id"] for w in doc["usage"]["windows"]], ["session", "week"])
        self.assertEqual(doc["usage"], state["usage"])
        self.assertEqual(pb.to_epoch(doc["usage"]["fetched_at"]), NOW - 5)
        self.assertEqual(state["last_fetch_at"], NOW)

    def test_usage_carried_forward_on_unavailable_reason(self):
        prev = {"fetched_at": pb.iso(NOW - 900), "windows": [{"id": "week", "used_percent": 50.0}]}
        a = StubAdapter([oauth()], picked_id="oa1111",
                        snapshots=[snapshot(unavailable="Only for OAuth accounts")])
        doc, state, logs = run_tick(a, state={**pb.empty_state(), "usage": prev})
        self.assertEqual(doc["usage"], prev)
        self.assertEqual(state["usage"], prev)
        self.assertTrue(any("unavailable_reason" in l for l in logs))

    def test_usage_carried_forward_on_failed_fetch(self):
        prev = {"fetched_at": pb.iso(NOW - 900), "windows": [{"id": "week", "used_percent": 50.0}]}
        for adapter in (StubAdapter([oauth()], picked_id="oa1111", snapshots=[]),
                        StubAdapter([oauth()], picked_id="oa1111", raise_in="fetch"),
                        StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot(windows=[])])):
            doc, state, _ = run_tick(adapter, state={**pb.empty_state(), "usage": prev})
            self.assertEqual(doc["usage"], prev)
            self.assertEqual(doc["mode"], "subscription")

    def test_fetch_cadence_600s(self):
        a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot()] * 5)
        state = pb.empty_state()
        for offset, expect in ((0, 1), (300, 1), (599, 1), (600, 2), (900, 2), (1200, 3)):
            _, state, _ = run_tick(a, state=state, now=NOW + offset)
            self.assertEqual(len(a.fetch_calls), expect, f"offset {offset}")

    def test_cadence_counts_failed_attempts(self):
        a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[])
        state = pb.empty_state()
        _, state, _ = run_tick(a, state=state)
        _, state, _ = run_tick(a, state=state, now=NOW + 300)
        self.assertEqual(len(a.fetch_calls), 1)

    def test_future_last_fetch_is_treated_as_skew(self):
        self.assertTrue(pb.fetch_due({"last_fetch_at": NOW + 3600}, NOW))
        self.assertFalse(pb.fetch_due({"last_fetch_at": NOW + 60}, NOW))

    def test_api_key_mode_carries_usage_and_does_not_fetch_without_fallback(self):
        prev = {"fetched_at": pb.iso(NOW - 900), "windows": [{"id": "session", "used_percent": 100.0}]}
        a = StubAdapter([apikey(priority=0)], picked_id="ak2222", snapshots=[snapshot()])
        doc, _, _ = run_tick(a, state={**pb.empty_state(), "usage": prev})
        self.assertEqual(doc["usage"], prev)
        self.assertEqual(a.fetch_calls, [])

    def test_unknown_mode_has_no_usage_but_state_keeps_it(self):
        prev = {"fetched_at": pb.iso(NOW - 900), "windows": [{"id": "session", "used_percent": 10.0}]}
        a = StubAdapter([oauth()], picked_id="oa1111", strategy="random")
        doc, state, _ = run_tick(a, state={**pb.empty_state(), "usage": prev})
        self.assertIsNone(doc["usage"])
        self.assertEqual(state["usage"], prev)


class FallbackOneShotTests(unittest.TestCase):
    def test_fetch_once_per_episode_with_oauth_entry(self):
        a = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222",
                        snapshots=[snapshot([window("Current session", 100.0)])] * 3)
        state = pb.empty_state()
        doc, state, _ = run_tick(a, state=state)
        self.assertEqual(a.fetch_calls, ["oa1111"])  # explicitly the OAuth entry
        self.assertEqual(doc["usage"]["windows"][0]["used_percent"], 100.0)
        self.assertTrue(state["fallback_fetch_done"])
        for offset in (300, 600, 1200, 7200):
            doc, state, _ = run_tick(a, state=state, now=NOW + offset)
            self.assertEqual(doc["mode"], "api_key")
        self.assertEqual(a.fetch_calls, ["oa1111"])

    def test_episode_resets_when_subscription_returns(self):
        fb = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222", snapshots=[None, None])
        sub = StubAdapter([oauth(), apikey()], picked_id="oa1111", snapshots=[None])
        state = pb.empty_state()
        _, state, _ = run_tick(fb, state=state)
        _, state, _ = run_tick(fb, state=state, now=NOW + 300)
        self.assertEqual(fb.fetch_calls, ["oa1111"])
        _, state, _ = run_tick(sub, state=state, now=NOW + 600)
        self.assertFalse(state["fallback_fetch_done"])
        _, state, _ = run_tick(fb, state=state, now=NOW + 900)
        self.assertEqual(fb.fetch_calls, ["oa1111", "oa1111"])

    def test_unknown_mode_does_not_reset_episode(self):
        fb = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222")
        unk = StubAdapter([benched_oauth()], picked_id=None)
        state = pb.empty_state()
        _, state, _ = run_tick(fb, state=state)
        _, state, _ = run_tick(unk, state=state, now=NOW + 300)
        _, state, _ = run_tick(fb, state=state, now=NOW + 600)
        self.assertEqual(fb.fetch_calls, ["oa1111"])

    def test_failed_fallback_fetch_keeps_previous_usage(self):
        prev = {"fetched_at": pb.iso(NOW - 900), "windows": [{"id": "session", "used_percent": 97.0}]}
        a = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222", snapshots=[None])
        doc, state, _ = run_tick(a, state={**pb.empty_state(), "usage": prev})
        self.assertEqual(doc["usage"], prev)
        self.assertTrue(state["fallback_fetch_done"])


# ------------------------------------------------------------------ privacy

class PrivacyTests(unittest.TestCase):
    def test_label_and_tokens_never_copied(self):
        with tempfile.TemporaryDirectory() as root:
            # The raising adapters run first: a failed tick now overwrites the output with "unknown".
            for adapter in (
                StubAdapter([oauth()], picked_id="oa1111", raise_in="pool"),
                StubAdapter([oauth()], picked_id="oa1111", raise_in="fetch"),
                StubAdapter([benched_oauth(), apikey()], picked_id="ak2222", snapshots=[snapshot()]),
                StubAdapter([oauth(), apikey()], picked_id="oa1111", snapshots=[snapshot()]),
            ):
                pb.run(root, lambda log, a=adapter: a, now=NOW)
            blobs = []
            for dirpath, _dirs, files in os.walk(root):
                for name in files:
                    with open(os.path.join(dirpath, name), encoding="utf-8") as fh:
                        blobs.append(fh.read())
            everything = "\n".join(blobs)
            self.assertIn("Claude subscription", everything)
            for forbidden in (EMAIL, "example.com", "@", SECRET, API_SECRET, "SECRET", "boom"):
                self.assertNotIn(forbidden, everything)

    def test_entry_plain_drops_label_and_tokens(self):
        plain = pb.entry_plain(oauth())
        self.assertNotIn("label", plain)
        self.assertNotIn("access_token", plain)
        self.assertNotIn("runtime_api_key", plain)
        self.assertNotIn(SECRET, json.dumps(plain))


# ------------------------------------------------------------------ IO and entry point

def assert_contract(test, doc):
    """Spec section 1.1 checks for what the writer emits."""
    test.assertEqual(doc["version"], 1)
    test.assertIsNotNone(pb.to_epoch(doc["updated_at"]))
    test.assertIn(doc["mode"], ("subscription", "api_key", "unknown"))
    if "label" in doc:
        test.assertRegex(doc["label"], r"^[\w ._-]{1,32}$")
        test.assertNotIn("@", doc["label"])
    fb = doc.get("fallback")
    if fb is not None:
        test.assertIsInstance(fb["active"], bool)
        test.assertIn(fb.get("reason", "other"), pb.FALLBACK_REASONS)
        for key in ("since", "until"):
            if key in fb:
                test.assertIsNotNone(pb.to_epoch(fb[key]))
    usage = doc.get("usage")
    if usage is not None:
        test.assertIsNotNone(pb.to_epoch(usage["fetched_at"]))
        test.assertLessEqual(len(usage["windows"]), 6)
        for w in usage["windows"]:
            test.assertRegex(w["id"], r"^[a-z0-9_]{1,24}$")
            test.assertTrue(math.isfinite(w["used_percent"]))
            test.assertGreaterEqual(w["used_percent"], 0)
            test.assertLessEqual(w["used_percent"], 100)
            if "resets_at" in w:
                test.assertIsNotNone(pb.to_epoch(w["resets_at"]))
            if "label" in w:
                test.assertLessEqual(len(w["label"]), 24)


class WriteTests(unittest.TestCase):
    def test_atomic_write_mode_and_contract(self):
        with tempfile.TemporaryDirectory() as root:
            a = StubAdapter([oauth(), apikey()], picked_id="oa1111", snapshots=[snapshot()])
            self.assertEqual(pb.run(root, lambda log: a, now=NOW), 0)
            p = pb.paths(root)
            self.assertTrue(os.path.exists(p["out"]))
            self.assertFalse(os.path.exists(p["tmp"]))
            self.assertEqual(os.listdir(os.path.join(root, "notes")), ["pulse_billing.json"])
            self.assertEqual(stat.S_IMODE(os.stat(p["out"]).st_mode), 0o644)
            with open(p["out"], encoding="utf-8") as fh:
                doc = json.load(fh)
            assert_contract(self, doc)
            self.assertEqual(doc["mode"], "subscription")
            self.assertLess(os.path.getsize(p["out"]), 64 * 1024)
            with open(p["state"], encoding="utf-8") as fh:
                state = json.load(fh)
            self.assertEqual(state["counts"], {"oa1111": 10, "ak2222": 3})
            self.assertFalse(os.path.exists(p["log"]))

    def test_fallback_document_matches_contract(self):
        with tempfile.TemporaryDirectory() as root:
            a = StubAdapter([benched_oauth(), apikey()], picked_id="ak2222", snapshots=[snapshot()])
            pb.run(root, lambda log: a, now=NOW)
            with open(pb.paths(root)["out"], encoding="utf-8") as fh:
                doc = json.load(fh)
            assert_contract(self, doc)
            self.assertEqual(doc["mode"], "api_key")
            self.assertEqual(doc["fallback"]["reason"], "five_hour")

    def test_state_round_trip_across_runs(self):
        with tempfile.TemporaryDirectory() as root:
            a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot(), snapshot()])
            pb.run(root, lambda log: a, now=NOW)
            pb.run(root, lambda log: a, now=NOW + 300)
            self.assertEqual(len(a.fetch_calls), 1)  # cadence survives the state file
            pb.run(root, lambda log: a, now=NOW + 600)
            self.assertEqual(len(a.fetch_calls), 2)

    def test_garbled_state_is_ignored(self):
        with tempfile.TemporaryDirectory() as root:
            p = pb.paths(root)
            os.makedirs(os.path.dirname(p["state"]))
            with open(p["state"], "w") as fh:
                fh.write("{not json")
            self.assertEqual(pb.load_state(p["state"]), pb.empty_state())

    def test_adapter_raises_exit_zero_and_one_log_line(self):
        for where in ("provider", "strategy", "pool"):
            with tempfile.TemporaryDirectory() as root:
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    code = pb.main(env={"PULSE_BILLING_HERMES_HOME": root},
                                   adapter_factory=lambda log, w=where: StubAdapter([oauth()], "oa1111", raise_in=w))
                self.assertEqual(code, 0)
                self.assertEqual(out.getvalue(), "")
                self.assertEqual(err.getvalue(), "")
                with open(pb.paths(root)["log"], encoding="utf-8") as fh:
                    lines = fh.read().splitlines()
                self.assertEqual(len(lines), 1)
                self.assertRegex(lines[0], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ tick: RuntimeError$")
                with open(pb.paths(root)["out"], encoding="utf-8") as fh:
                    doc = json.load(fh)
                assert_contract(self, doc)
                self.assertEqual(doc["mode"], "unknown")
                self.assertNotIn("provider", doc)
                self.assertIsNone(doc["usage"])
                self.assertIsNone(doc["fallback"])

    def test_adapter_raise_replaces_previous_output_with_unknown(self):
        # Review item 1: degrade to unknown, never leave the old mode on screen.
        for previous in (StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot()]),
                         StubAdapter([benched_oauth(), apikey()], picked_id="ak2222")):
            with tempfile.TemporaryDirectory() as root:
                pb.run(root, lambda log, a=previous: a, now=NOW)
                with open(pb.paths(root)["out"]) as fh:
                    self.assertNotEqual(json.load(fh)["mode"], "unknown")
                with open(pb.paths(root)["state"]) as fh:
                    state_before = fh.read()
                pb.run(root, lambda log: StubAdapter([], raise_in="pool"), now=NOW + 300)
                with open(pb.paths(root)["out"]) as fh:
                    doc = json.load(fh)
                self.assertEqual(doc["mode"], "unknown")
                self.assertEqual(pb.to_epoch(doc["updated_at"]), NOW + 300)
                self.assertFalse(os.path.exists(pb.paths(root)["tmp"]))
                with open(pb.paths(root)["state"]) as fh:
                    self.assertEqual(fh.read(), state_before)  # a failed tick leaves state alone

    def test_factory_raising_is_contained(self):
        def factory(log):
            raise ImportError("no hermes here")
        with tempfile.TemporaryDirectory() as root:
            self.assertEqual(pb.main(env={"PULSE_BILLING_HERMES_HOME": root}, adapter_factory=factory), 0)
            with open(pb.paths(root)["log"]) as fh:
                self.assertIn("tick: ImportError", fh.read())
            with open(pb.paths(root)["out"]) as fh:
                self.assertEqual(json.load(fh)["mode"], "unknown")

    def test_fetch_exception_logs_class_only(self):
        with tempfile.TemporaryDirectory() as root:
            a = StubAdapter([oauth()], picked_id="oa1111", raise_in="fetch")
            pb.run(root, lambda log: a, now=NOW)
            with open(pb.paths(root)["log"]) as fh:
                text = fh.read()
            self.assertIn("fetch_usage: RuntimeError", text)
            self.assertNotIn("boom", text)
            with open(pb.paths(root)["out"]) as fh:
                self.assertEqual(json.load(fh)["mode"], "subscription")

    def test_pulse_billing_hermes_home_honoured(self):
        self.assertEqual(pb.output_root({"PULSE_BILLING_HERMES_HOME": "/tmp/a", "HERMES_HOME": "/tmp/b"}), "/tmp/a")
        self.assertEqual(pb.output_root({"HERMES_HOME": "/tmp/b"}), "/tmp/b")
        self.assertEqual(pb.output_root({}), os.path.expanduser("~/.hermes"))
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot()])
            pb.main(env={"PULSE_BILLING_HERMES_HOME": root, "HERMES_HOME": other},
                    adapter_factory=lambda log: a)
            self.assertTrue(os.path.exists(os.path.join(root, "notes", "pulse_billing.json")))
            self.assertEqual(os.listdir(other), [])


class _Lock:
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class StubPool:
    """Stands in for a Hermes CredentialPool. ``finder`` replaces ``_available_entries``;
    ``finder=False`` removes the method entirely."""

    def __init__(self, entries, picked_id=None, finder=None, lock=True):
        self._entries = [SimpleNamespace(**e) for e in entries]
        self._picked_id = picked_id
        if lock:
            self._lock = _Lock()
        if finder is not False:
            self._available_entries = finder or (
                lambda model=None: ([e for e in self._entries if pb.entry_available(e, NOW, model)], []))

    def entries(self):
        return list(self._entries)

    def peek(self, model=None):
        return next((e for e in self._entries if e.id == self._picked_id), None)


class TestAdapter(pb.HermesAdapter):
    """HermesAdapter with its two import points replaced; never imports Hermes."""

    def __init__(self, log, pool, snapshot_result=None):
        self._log = log
        self._pool = None
        self._stub_pool = pool
        self.usage_calls = []
        self._snapshot = snapshot_result

    def _load_pool(self, provider):
        return self._stub_pool

    def _usage_api(self):
        def fetch(provider, *, api_key=None, on_error=None, **kw):
            self.usage_calls.append({"provider": provider, "api_key": api_key, **kw})
            return self._snapshot

        return fetch, lambda exc: type(exc).__name__

    def active_provider(self):
        return "anthropic"

    def pool_strategy(self, provider):
        return "fill_first"

    def configured_model(self):
        return None


class AdapterTests(unittest.TestCase):
    def test_available_ids_from_pool_shapes(self):
        # Review item 2: missing method, wrong shape, or raising -> None plus one log line.
        entries = [benched_oauth(), apikey()]
        good = StubPool(entries)
        logs = []
        self.assertEqual(pb.available_ids_from_pool(good, None, logs.append), ["ak2222"])
        self.assertEqual(logs, [])
        shapes = {
            "missing": StubPool(entries, finder=False),
            "no_lock": StubPool(entries, lock=False),
            "list_not_tuple": StubPool(entries, finder=lambda model=None: [SimpleNamespace(id="ak2222"), SimpleNamespace(id="x")]),
            "three_tuple": StubPool(entries, finder=lambda model=None: ([], [], [])),
            "no_ids": StubPool(entries, finder=lambda model=None: ([object()], [])),
        }
        for name, pool in shapes.items():
            logs = []
            self.assertIsNone(pb.available_ids_from_pool(pool, None, logs.append), name)
            self.assertEqual(logs, ["available_entries: unavailable"], name)

        def boom(model=None):
            raise TypeError("signature changed")
        logs = []
        self.assertIsNone(pb.available_ids_from_pool(StubPool(entries, finder=boom), None, logs.append))
        self.assertEqual(logs, ["available_entries: TypeError"])

    def test_pool_without_private_api_reports_no_fallback_end_to_end(self):
        for finder in (False, lambda model=None: [SimpleNamespace(id="ak2222")]):
            pool = StubPool([benched_oauth(), apikey()], picked_id="ak2222", finder=finder)
            logs = []
            adapter = TestAdapter(logs.append, pool)
            doc, _ = pb.tick(adapter, pb.empty_state(), NOW, logs.append)
            self.assertEqual(doc["mode"], "api_key")
            self.assertIsNone(doc["fallback"])
            self.assertIn("available_entries: unavailable", logs)
            self.assertEqual(adapter.usage_calls, [])

    def test_subscription_fetch_uses_the_serving_entrys_token(self):
        # Review item 5: two OAuth accounts; peek() serves the second. The usage must be that
        # account's, so the fetch passes its own token explicitly.
        first = oauth(id="oa1111", priority=0, last_status="exhausted", last_error_code=429,
                      last_error_reset_at=NOW + 3600, runtime_api_key="tok-first", access_token="tok-first")
        second = oauth(id="oa3333", priority=1, runtime_api_key="tok-second", access_token="tok-second")
        pool = StubPool([first, second], picked_id="oa3333")
        adapter = TestAdapter(lambda m: None, pool, snapshot_result=snapshot())
        doc, _ = pb.tick(adapter, pb.empty_state(), NOW, lambda m: None)
        self.assertEqual(doc["mode"], "subscription")
        self.assertEqual(len(adapter.usage_calls), 1)
        self.assertEqual(adapter.usage_calls[0]["api_key"], "tok-second")
        self.assertEqual(adapter.usage_calls[0]["provider"], "anthropic")
        self.assertNotIn("tok-", json.dumps(doc))

    def test_fallback_fetch_uses_the_benched_entrys_token(self):
        pool = StubPool([benched_oauth() | {"runtime_api_key": "tok-oauth"}, apikey()], picked_id="ak2222")
        adapter = TestAdapter(lambda m: None, pool, snapshot_result=snapshot())
        pb.tick(adapter, pb.empty_state(), NOW, lambda m: None)
        self.assertEqual([c["api_key"] for c in adapter.usage_calls], ["tok-oauth"])

    def test_no_token_means_no_fetch(self):
        pool = StubPool([oauth(runtime_api_key="")], picked_id="oa1111")
        logs = []
        adapter = TestAdapter(logs.append, pool, snapshot_result=snapshot())
        pb.tick(adapter, pb.empty_state(), NOW, logs.append)
        self.assertEqual(adapter.usage_calls, [])
        self.assertIn("fetch_usage: entry has no usable OAuth token, skipped", logs)

    def test_oauth_token_for(self):
        entries = [oauth(runtime_api_key=" t1 "), apikey()]
        self.assertEqual(pb.oauth_token_for(entries, "oa1111"), "t1")
        self.assertEqual(pb.oauth_token_for(entries, "ak2222"), "")   # not OAuth
        self.assertEqual(pb.oauth_token_for(entries, "nope"), "")
        self.assertEqual(pb.oauth_token_for(entries, None), "")


class SymlinkTests(unittest.TestCase):
    """Review item 6: a symlink planted at the tmp, state or log path is never followed."""

    def _victim(self, d):
        victim = os.path.join(d, "victim.txt")
        with open(victim, "w") as fh:
            fh.write("original")
        return victim

    def test_planted_tmp_symlink_is_not_followed(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            victim = self._victim(other)
            p = pb.paths(root)
            os.makedirs(os.path.dirname(p["tmp"]))
            os.symlink(victim, p["tmp"])
            a = StubAdapter([oauth()], picked_id="oa1111", snapshots=[snapshot()])
            pb.run(root, lambda log: a, now=NOW)
            with open(victim) as fh:
                self.assertEqual(fh.read(), "original")
            self.assertFalse(os.path.lexists(p["tmp"]))
            self.assertFalse(os.path.islink(p["out"]))
            with open(p["out"]) as fh:
                self.assertEqual(json.load(fh)["mode"], "subscription")

    def test_planted_state_tmp_symlink_is_not_followed(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            victim = self._victim(other)
            p = pb.paths(root)
            state_tmp = os.path.join(os.path.dirname(p["state"]), "." + os.path.basename(p["state"]) + ".tmp")
            os.makedirs(os.path.dirname(state_tmp))
            os.symlink(victim, state_tmp)
            pb.run(root, lambda log: StubAdapter([oauth()], picked_id="oa1111"), now=NOW)
            with open(victim) as fh:
                self.assertEqual(fh.read(), "original")
            self.assertEqual(stat.S_IMODE(os.stat(p["state"]).st_mode), 0o600)

    def test_planted_log_symlink_is_not_followed(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            victim = self._victim(other)
            p = pb.paths(root)
            os.makedirs(os.path.dirname(p["log"]))
            os.symlink(victim, p["log"])
            pb.make_logger(p["log"])("tick: RuntimeError")
            with open(victim) as fh:
                self.assertEqual(fh.read(), "original")

    def test_stale_regular_tmp_is_replaced(self):
        with tempfile.TemporaryDirectory() as root:
            p = pb.paths(root)
            os.makedirs(os.path.dirname(p["tmp"]))
            with open(p["tmp"], "w") as fh:
                fh.write("leftover from a crash")
            pb.run(root, lambda log: StubAdapter([oauth()], picked_id="oa1111"), now=NOW)
            self.assertFalse(os.path.exists(p["tmp"]))
            with open(p["out"]) as fh:
                self.assertEqual(json.load(fh)["mode"], "subscription")


class MiscTests(unittest.TestCase):
    def test_to_epoch_formats(self):
        self.assertEqual(pb.to_epoch(1796400000), 1796400000.0)
        self.assertEqual(pb.to_epoch(1796400000000), 1796400000.0)
        self.assertEqual(pb.to_epoch("2026-12-04T17:20:00Z"),
                         datetime(2026, 12, 4, 17, 20, tzinfo=timezone.utc).timestamp())
        self.assertEqual(pb.to_epoch("2026-12-04T17:20:00+00:00"), pb.to_epoch("2026-12-04T17:20:00Z"))
        self.assertIsNone(pb.to_epoch("garbage"))
        self.assertIsNone(pb.to_epoch(float("inf")))
        self.assertIsNone(pb.to_epoch(True))
        self.assertEqual(pb.iso(0), "1970-01-01T00:00:00Z")

    def test_module_does_not_import_hermes(self):
        for name in ("agent", "agent.credential_pool", "hermes_cli", "hermes_cli.config"):
            self.assertNotIn(name, sys.modules)

    def test_no_em_dashes_in_sources(self):
        here = os.path.dirname(os.path.abspath(__file__))
        for name in ("pulse_billing.py", "test_pulse_billing.py"):
            with open(os.path.join(here, name), encoding="utf-8") as fh:
                self.assertNotIn("\u2014", fh.read(), name)


if __name__ == "__main__":
    unittest.main()
