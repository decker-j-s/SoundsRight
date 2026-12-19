"""Test harness for the AccuracyKeyboard prompt.

  python3 check.py "我昨天不去学校"            check one or more messages
  python3 check.py --file tests.txt            check a test file, write results.html
  python3 check.py --model claude-sonnet-5-5 --file tests.txt   compare models
  python3 check.py --grade grade-tests.txt     test the Practice "redo" grader
  python3 check.py --drill-grade drill-grade-tests.txt   test the "say it naturally" grader
  python3 check.py --drills "point|mistake|fix" ...      see the drills written for some weak points

Uses the same prompt (Keyboard/prompt.md), JSON shape and guardrail as the
iPhone keyboard. The API key comes from ANTHROPIC_API_KEY, or else from
Keyboard/Secrets.swift, so you only have to paste it in one place.
"""

import argparse
import unicodedata
import difflib
import html
import json
import os
import re
import sys
import time
from pathlib import Path

import anthropic

HERE = Path(__file__).parent
PROMPT_FILE = HERE / "Keyboard" / "prompt.md"
SECRETS_FILE = HERE / "Keyboard" / "Secrets.swift"

# Same schema as ClaudeClient.swift. Structured outputs make the API
# guarantee the reply is JSON in exactly this shape.
# Tagging for the mistake journal (same as ClaudeClient.tag in the app).
# Tag lists match Tags in Keyboard/CheckResult.swift; keep them in sync.
TAG_PROMPT_FILE = HERE / "Keyboard" / "tag-prompt.md"
TOPICS = ["making plans", "food & restaurants", "booking & reservations", "school & classes",
          "work", "shopping", "travel & directions", "feelings & relationships", "health",
          "small talk", "other"]
MISTAKE_TYPES = ["grammar", "word choice", "word order", "measure word", "particle",
                 "missing word", "tone", "english gap", "other"]
TAG_SCHEMA = {
    "type": "object",
    "properties": {
        "topic": {"type": "string", "enum": TOPICS},
        "labels": {"type": "array", "items": {
            "type": "object",
            "properties": {"type": {"type": "string", "enum": MISTAKE_TYPES}, "point": {"type": "string"}},
            "required": ["type", "point"], "additionalProperties": False}},
    },
    "required": ["topic", "labels"], "additionalProperties": False,
}

SCHEMA = {
    "type": "object",
    "properties": {
        "verdict": {"type": "string", "enum": ["natural", "not_natural", "error", "unclear"]},
        "corrected": {"type": "string"},
        "changes": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "from": {"type": "string"},
                    "to": {"type": "string"},
                    "reason": {"type": "string"},
                },
                "required": ["from", "to", "reason"],
                "additionalProperties": False,
            },
        },
        "native_version": {"type": "string"},
    },
    "required": ["verdict", "corrected", "changes", "native_version"],
    "additionalProperties": False,
}


# Practice › Redo grader (same as ClaudeClient.grade in the app).
GRADE_PROMPT_FILE = HERE / "Keyboard" / "grade-prompt.md"
GRADE_SCHEMA = {
    "type": "object",
    "properties": {
        "verdict": {"type": "string", "enum": ["correct", "not_natural", "error", "different", "unclear"]},
        "reason": {"type": "string"},
        "corrected": {"type": "string"},
    },
    "required": ["verdict", "reason", "corrected"],
    "additionalProperties": False,
}


def grade(client, model, effort, original, saved_fix, tone, answer):
    """Grade a redo answer. Same user message layout as the app."""
    user = f"ORIGINAL: {original}\nSAVED FIX: {saved_fix}\nTONE: {tone}\nANSWER: {answer}"
    response = client.messages.create(
        model=model, max_tokens=2000, system=cached(GRADE_PROMPT_FILE.read_text(encoding="utf-8")),
        messages=[{"role": "user", "content": user}],
        output_config={"effort": effort, "format": {"type": "json_schema", "schema": GRADE_SCHEMA}},
    )
    if response.stop_reason in ("refusal", "max_tokens"):
        raise RuntimeError(f"stopped: {response.stop_reason}")
    return json.loads(next(block.text for block in response.content if block.type == "text"))


DRILL_PROMPT_FILE = HERE / "Keyboard" / "drill-prompt.md"
DRILL_GRADE_PROMPT_FILE = HERE / "Keyboard" / "drill-grade-prompt.md"
DRILL_SCHEMA = {
    "type": "object",
    "properties": {
        "drills": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"point": {"type": "string"}, "situation": {"type": "string"}, "example": {"type": "string"}},
                "required": ["point", "situation", "example"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["drills"],
    "additionalProperties": False,
}


# Same as GRADE_SCHEMA plus `native` and `tip` (ClaudeClient.drillGradeSchema).
DRILL_GRADE_SCHEMA = {
    "type": "object",
    "properties": {
        "verdict": {"type": "string", "enum": ["correct", "not_natural", "error", "different", "unclear"]},
        "reason": {"type": "string"},
        "corrected": {"type": "string"},
        "native": {"type": "string"},
        "tip": {"type": "string"},
    },
    "required": ["verdict", "reason", "corrected", "native", "tip"],
    "additionalProperties": False,
}


def ask_json(client, model, effort, system_file, user, schema, max_tokens=2000):
    """One structured-output request; returns the parsed JSON."""
    response = client.messages.create(
        model=model, max_tokens=max_tokens, system=cached(system_file.read_text(encoding="utf-8")),
        messages=[{"role": "user", "content": user}],
        output_config={"effort": effort, "format": {"type": "json_schema", "schema": schema}},
    )
    if response.stop_reason in ("refusal", "max_tokens"):
        raise RuntimeError(f"stopped: {response.stop_reason}")
    return json.loads(next(block.text for block in response.content if block.type == "text"))


def make_drills(client, points):
    """Same as ClaudeClient.makeDrills. points = [(point, original, corrected)]."""
    lines = "\n".join(f"{i}. {p}\n   Their mistake: {o} → fixed: {c}" for i, (p, o, c) in enumerate(points, 1))
    return ask_json(client, "claude-sonnet-5-5", "low", DRILL_PROMPT_FILE, f"Weak points:\n{lines}",
                    DRILL_SCHEMA, max_tokens=3000)["drills"]


def run_drill_grade_tests(client, model, effort, path):
    """Test file lines: situation | point | example | answer | expected [| native|none]
    expected = correct, error, fix (not_natural or error), different or unclear.
    Optional last column (correct answers only): native = must suggest a more
    native version, none = must leave `native` empty (already sounds native)."""
    cases = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            cases.append([part.strip() for part in line.split("|")])
    passed, times = 0, []
    for situation, point, example, answer, expected, *native_expected in cases:
        user = f"SITUATION: {situation}\nPOINT: {point}\nEXAMPLE: {example}\nANSWER: {answer}"
        start = time.time()
        try:
            r = ask_json(client, model, effort, DRILL_GRADE_PROMPT_FILE, user, DRILL_GRADE_SCHEMA)
        except (anthropic.APIError, RuntimeError) as e:
            print(f"✗ {answer}: {e}")
            continue
        times.append(time.time() - start)
        got = r["verdict"]
        ok = got == expected or (expected == "fix" and got in ("not_natural", "error"))
        native_note = ""
        if native_expected:
            has_native = bool(r["native"].strip()) and r["native"].strip() != answer
            want = native_expected[0]
            ok = ok and (has_native if want == "native" else not has_native)
            native_note = f", native {'given' if has_native else 'empty'} (want {want})"
        passed += ok
        print(f"{'  ' if ok else '✗ '}{answer}  expected {expected}, got {got}{native_note}  ({times[-1]:.1f}s)")
        print(f"     {situation}  →  {r['reason']}")
        if r["native"].strip():
            print(f"     natives often say: {r['native']}   ({r['tip']})")
        if got in ("not_natural", "error") and r["corrected"] != answer:
            print(f"     → {r['corrected']}")
    avg = sum(times) / len(times) if times else 0
    print(f"\n{passed}/{len(cases)} as expected   ({model}, effort {effort}, avg {avg:.1f}s)")


def run_grade_tests(client, model, effort, path):
    """Test file lines: original | saved fix | tone | answer | expected
    expected = correct, fix (not_natural or error both count), different or unclear."""
    cases = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        cases.append([part.strip() for part in line.split("|")])
    passed, times = 0, []
    for original, saved_fix, tone, answer, expected in cases:
        start = time.time()
        try:
            r = grade(client, model, effort, original, saved_fix, tone, answer)
        except (anthropic.APIError, RuntimeError) as e:
            print(f"✗ {answer}: {e}")
            continue
        times.append(time.time() - start)
        got = r["verdict"]
        ok = got == expected or (expected == "fix" and got in ("not_natural", "error"))
        passed += ok
        mark = "  " if ok else "✗ "
        print(f"{mark}{answer}  [{tone}]  expected {expected}, got {got}  ({times[-1]:.1f}s)")
        print(f"     Q: {original}   {r['reason']}")
        if got in ("not_natural", "error") and r["corrected"] != answer:
            print(f"     → {r['corrected']}")
    avg = sum(times) / len(times) if times else 0
    print(f"\n{passed}/{len(cases)} as expected   ({model}, effort {effort}, avg {avg:.1f}s)")


def cached(text):
    """System prompt with prompt caching, same as the app (ClaudeClient.send)."""
    return [{"type": "text", "text": text, "cache_control": {"type": "ephemeral"}}]


RUN_DEVICE_ID = str(__import__('uuid').uuid4()).upper()


class ServerClient:
    """Sends requests through the AccuracyKeyboard server (Server/), like the
    apps do, instead of straight to Claude. Looks like the anthropic client to
    the rest of this file: client.messages.create(...) works the same.

    The server picks the prompt itself from a task name ("check", "tag", …),
    so this finds the task by matching the prompt text against the same files."""

    def __init__(self, url, token):
        self.url = url.rstrip("/") + "/claude"
        self.token = token
        self.tasks = {f.read_text(encoding="utf-8"): task for task, f in [
            ("check", PROMPT_FILE), ("tag", TAG_PROMPT_FILE), ("grade", GRADE_PROMPT_FILE),
            ("drill", DRILL_PROMPT_FILE), ("drill-grade", DRILL_GRADE_PROMPT_FILE),
            ("word", HERE / "Keyboard" / "word-prompt.md")]}
        self.messages = self

    def create(self, model, max_tokens, system, messages, output_config):
        import urllib.request, urllib.error
        from types import SimpleNamespace
        body = {
            "task": self.tasks[system[0]["text"]],
            "user": messages[0]["content"],
            "schema": output_config["format"]["schema"],
            "effort": output_config["effort"],
            "maxTokens": max_tokens,
            "model": model,
        }
        request = urllib.request.Request(self.url, data=json.dumps(body).encode(), method="POST", headers={
            "content-type": "application/json", "x-app-token": self.token, "user-agent": "check.py",
            # A new anonymous device ID for each run, so test runs don't use up a
            # phone's daily limit. check.py never sends x-share: tests aren't saved.
            "x-device-id": RUN_DEVICE_ID})
        try:
            # python.org's Python on macOS has no certificate list of its own;
            # certifi's (installed with the anthropic library) fills that in.
            import ssl, certifi
            context = ssl.create_default_context(cafile=certifi.where())
            with urllib.request.urlopen(request, timeout=60, context=context) as response:
                data = json.loads(response.read())
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"server said {e.code}: {e.read().decode(errors='replace')}")
        return SimpleNamespace(
            stop_reason=data.get("stop_reason"),
            content=[SimpleNamespace(type=b.get("type"), text=b.get("text")) for b in data.get("content", [])])


def make_client():
    """Through the server if Secrets.swift has its address (same path as the
    apps), else straight to Claude with ANTHROPIC_API_KEY."""
    secrets = SECRETS_FILE.read_text() if SECRETS_FILE.exists() else ""
    url = re.search(r'serverURL\s*=\s*"([^"]+)"', secrets)
    token = re.search(r'appToken\s*=\s*"([^"]+)"', secrets)
    if url and token and not os.environ.get("ANTHROPIC_API_KEY"):
        return ServerClient(url.group(1), token.group(1))
    return anthropic.Anthropic(api_key=load_api_key())


def load_api_key():
    if os.environ.get("ANTHROPIC_API_KEY"):
        return os.environ["ANTHROPIC_API_KEY"]
    if SECRETS_FILE.exists():
        match = re.search(r'anthropicAPIKey\s*=\s*"([^"]+)"', SECRETS_FILE.read_text())
        if match and "PASTE" not in match.group(1):
            return match.group(1)
    sys.exit("No API key. Paste it into Keyboard/Secrets.swift (or set ANTHROPIC_API_KEY).")


def is_broken(result, message):
    """Same as ClaudeClient.isBroken: a "fix" with nothing in it."""
    if result["verdict"] not in ("not_natural", "error") or result["corrected"] == message:
        return False
    return not result["corrected"].strip() or not result["changes"]


def cards_match(result, message):
    """Same as ClaudeClient.cardsMatch: doing what the change cards say to the
    message gives exactly the corrected sentence. Can't tell (empty `from`, or
    not found) counts as a match."""
    if result["verdict"] not in ("not_natural", "error") or result["corrected"] == message:
        return True
    text = message
    for c in result["changes"]:
        if not c["from"] or c["from"] not in text:
            return True
        text = text.replace(c["from"], c["to"], 1)
    # Spaces and punctuation don't count: "我想 sign up 这个课" -> "我想报名这个课"
    # drops the spaces around the English, and a comma the model added without
    # a card still shows in the red/green view.
    return letters_only(text) == letters_only(result["corrected"])


def letters_only(s):
    return "".join(ch for ch in s if not ch.isspace() and not unicodedata.category(ch).startswith("P"))


CHINESE_MARK = {",": "，", "?": "？", "!": "！", ":": "：", ";": "；"}


def is_chinese_character(ch):
    return "\u4e00" <= ch <= "\u9fff" or "\u3400" <= ch <= "\u4dbf"


def chinese_punctuation(result, message):
    """Same as ClaudeClient.chinesePunctuation: an English , ? ! : ; right after
    a Chinese character becomes the Chinese one, unless the learner typed that
    English mark themselves (the model sometimes writes 高,我很满足)."""
    def fix(text):
        out = []
        for i, ch in enumerate(text):
            if ch in CHINESE_MARK and ch not in message and i > 0 and is_chinese_character(text[i - 1]):
                out.append(CHINESE_MARK[ch])
            else:
                out.append(ch)
        return "".join(out)
    result["corrected"] = fix(result["corrected"])
    result["native_version"] = fix(result.get("native_version", ""))
    for c in result["changes"]:
        c["from"] = fix(c["from"])
        c["to"] = fix(c["to"])
    return result


def check(client, model, effort, message, tone="casual"):
    """Ask Claude about one message. Returns the parsed JSON dict.
    Same as the app: casual sends just the message; polite/formal add a tone line."""
    content = message if tone == "casual" else f"[tone: {tone}]\n{message}"
    # Same as the app: a broken fix (not natural, but empty or with no changes
    # listed) gets one automatic retry.
    mismatched = None
    for attempt in (1, 2):
        response = client.messages.create(
            model=model,
            max_tokens=4000,
            system=cached(PROMPT_FILE.read_text(encoding="utf-8")),
            messages=[{"role": "user", "content": content}],
            output_config={"effort": effort, "format": {"type": "json_schema", "schema": SCHEMA}},
        )
        if response.stop_reason == "refusal":
            raise RuntimeError("model declined to check this message")
        if response.stop_reason == "max_tokens":
            raise RuntimeError("reply was cut off")
        text = next(block.text for block in response.content if block.type == "text")
        result = chinese_punctuation(json.loads(text), message)
        if is_broken(result, message):
            print(f"  (broken answer on try {attempt}: {result['verdict']}, corrected={result['corrected']!r}, "
                  f"{len(result['changes'])} changes)", file=sys.stderr)
            continue
        if cards_match(result, message):
            break
        # Same as the app: cards that don't match the corrected sentence get
        # one retry; if the second answer doesn't match either, keep it.
        print(f"  (cards don't match corrected on try {attempt}: {message!r} -> {result['corrected']!r}, "
              f"cards {[(c['from'], c['to']) for c in result['changes']]})", file=sys.stderr)
        mismatched = result
    else:
        if mismatched is None:
            raise RuntimeError("no clear answer after 2 tries")
        result = mismatched

    # The guardrail (same as the keyboard): natural verdict or no actual
    # change means ✓ with no changes, whatever else the model said.
    # "unclear" (couldn't tell what the message means) is checked first,
    # same as the app, so it never turns into ✓.
    if result["verdict"] == "unclear":
        result.update(corrected=message, changes=[])
    elif result["verdict"] == "natural" or result["corrected"] == message:
        result.update(verdict="natural", corrected=message, changes=[])
    return result


def tag(client, model, message, result, tone="casual", existing_points=()):
    """Label a correction (topic + one type/point per change), like the app's journal does."""
    changes = "\n".join(f"{i + 1}. {c['from'] or '—'} → {c['to'] or '—'} ({c['reason']})"
                        for i, c in enumerate(result["changes"]))
    user = ""
    if existing_points:
        user += "Existing point names:\n" + "\n".join(f"- {p}" for p in existing_points) + "\n\n"
    user += f"Tone: {tone}\nOriginal: {message}\nCorrected: {result['corrected']}\nChanges:\n{changes}"
    response = client.messages.create(
        model=model, max_tokens=2000, system=cached(TAG_PROMPT_FILE.read_text(encoding="utf-8")),
        messages=[{"role": "user", "content": user}],
        output_config={"effort": "low", "format": {"type": "json_schema", "schema": TAG_SCHEMA}},
    )
    return json.loads(next(block.text for block in response.content if block.type == "text"))


def diff(original, corrected):
    """Character diff -> list of (kind, text), kind in same/removed/added.
    Python's version of Diff.swift (a different algorithm, same idea)."""
    out = []
    matcher = difflib.SequenceMatcher(None, original, corrected, autojunk=False)
    for op, a1, a2, b1, b2 in matcher.get_opcodes():
        if op == "equal":
            out.append(("same", original[a1:a2]))
        if op in ("delete", "replace"):
            out.append(("removed", original[a1:a2]))
        if op in ("insert", "replace"):
            out.append(("added", corrected[b1:b2]))
    return out


def terminal_diff(original, corrected):
    colors = {"same": "", "removed": "\033[9;31m", "added": "\033[32m"}  # 9 = strikethrough
    return "".join(f"{colors[k]}{t}\033[0m" if colors[k] else t for k, t in diff(original, corrected))


def read_tests(path):
    """Lines look like `message | natural`, `message | fix`, or `message | fix | polite`. # starts a comment.
    A fix can also say what the corrected text must or must not contain, so a wrong
    fix fails too: `message | fix | has: 订 | not: 想念, 这样` (items split by commas)."""
    tests = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = [p.strip() for p in line.split("|")]
        message = parts[0]
        label = parts[1].lower() if len(parts) > 1 else ""
        tone, has, has_not = "casual", [], []
        for part in parts[2:]:
            if part.startswith("has:"):
                has = [x.strip() for x in part[4:].split(",") if x.strip()]
            elif part.startswith("not:"):
                has_not = [x.strip() for x in part[4:].split(",") if x.strip()]
            elif part:
                tone = part.lower()
        tests.append((message, label, tone, has, has_not))
    return tests


def fix_problems(corrected, has, has_not):
    """What's wrong with the fix itself: a piece it must contain is missing,
    or a piece it must not contain is still (or newly) there."""
    return ([f"missing {x}" for x in has if x not in corrected] +
            [f"still has {x}" for x in has_not if x in corrected])


def outcome(label, verdict):
    """Compare what we expected with what the model did."""
    if label == "natural":
        return "ok" if verdict == "natural" else "FALSE ALARM"  # the worst kind of mistake
    if label == "fix":
        return "ok" if verdict in ("not_natural", "error") else "MISSED"
    if label == "unclear":
        return "ok" if verdict == "unclear" else "SHOULD BE UNCLEAR"
    return ""


LABELS = {"natural": "✓ natural", "not_natural": "不太自然", "error": "有错", "unclear": "? 看不懂"}


def write_html(rows, model, path):
    def diff_html(original, corrected):
        tags = {"same": "{}", "removed": "<del>{}</del>", "added": "<ins>{}</ins>"}
        return "".join(tags[k].format(html.escape(t)) for k, t in diff(original, corrected))

    cards = []
    for r in rows:
        if "error_text" in r:
            body = f'<p class="err">{html.escape(r["error_text"])}</p>'
        else:
            res = r["result"]
            changes = "".join(
                f'<li><b>{html.escape(c["from"] or "—")} → {html.escape(c["to"] or "—")}</b> '
                f'{html.escape(c["reason"])}</li>'
                for c in res["changes"]
            )
            native = ""
            if res["native_version"] and res["native_version"] != res["corrected"]:
                native = f'<p class="native">Native: {html.escape(res["native_version"])}</p>'
            body = (
                f'<p class="msg">{diff_html(r["message"], res["corrected"])}</p>'
                f'<ul>{changes}</ul>{native}'
            )
        badge = f'<span class="badge {r["verdict"]}">{LABELS.get(r["verdict"], "error")}</span>'
        flag = f'<span class="flag">{r["outcome"]}</span>' if r["outcome"] not in ("", "ok") else ""
        expected = f'<span class="expected">expected: {r["label"]}</span>' if r["label"] else ""
        cards.append(f'<div class="card">{badge}{flag}{expected}{body}</div>')

    labeled = [r for r in rows if r["outcome"]]
    passed = sum(r["outcome"] == "ok" for r in labeled)
    false_alarms = sum(r["outcome"] == "FALSE ALARM" for r in labeled)
    missed = sum(r["outcome"] == "MISSED" for r in labeled)
    bad_fixes = sum(r["outcome"].startswith("BAD FIX") for r in labeled)
    summary = (
        f"{passed}/{len(labeled)} as expected · {false_alarms} false alarms · {missed} missed · {bad_fixes} bad fixes"
        if labeled else f"{len(rows)} messages"
    )

    path.write_text(f"""<!doctype html>
<html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Check results</title>
<style>
  :root {{ color-scheme: light dark; --bg:#fafafa; --card:#fff; --text:#1d1d1f; --muted:#6e6e73; --line:#e5e5ea; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --bg:#111; --card:#1c1c1e; --text:#f2f2f7; --muted:#98989d; --line:#2c2c2e; }} }}
  body {{ background:var(--bg); color:var(--text); font:16px -apple-system, "PingFang SC", sans-serif; max-width:760px; margin:0 auto; padding:24px 16px; }}
  h1 {{ font-size:20px; margin:0 0 4px; }} .sub {{ color:var(--muted); margin:0 0 20px; }}
  .card {{ background:var(--card); border:1px solid var(--line); border-radius:12px; padding:14px 16px; margin-bottom:12px; }}
  .msg {{ font-size:22px; margin:8px 0; }}
  del {{ color:#e5484d; }} ins {{ color:#30a46c; text-decoration:none; font-weight:600; }}
  ul {{ margin:6px 0; padding-left:20px; color:var(--muted); }} li b {{ color:var(--text); font-weight:600; }}
  .native {{ color:var(--muted); font-size:14px; margin:6px 0 0; }}
  .badge {{ font-size:13px; font-weight:600; padding:2px 8px; border-radius:6px; }}
  .natural {{ background:#30a46c22; color:#30a46c; }} .not_natural {{ background:#f5a52422; color:#d18b00; }}
  .error, .failed {{ background:#e5484d22; color:#e5484d; }}
  .unclear {{ background:#f5a52422; color:#d18b00; }}
  .flag {{ margin-left:8px; font-size:13px; font-weight:700; color:#e5484d; }}
  .expected {{ float:right; font-size:13px; color:var(--muted); }}
  .err {{ color:#e5484d; }}
</style></head><body>
<h1>Check results</h1>
<p class="sub">{html.escape(model)} · {summary}</p>
{''.join(cards)}
</body></html>
""", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="Check Mandarin messages with the AccuracyKeyboard prompt.")
    parser.add_argument("messages", nargs="*", help="message(s) to check")
    parser.add_argument("--file", help="test file: one `message | natural|fix|unclear` per line")
    parser.add_argument("--model", default="claude-sonnet-5-5")  # same as the keyboard check
    parser.add_argument("--effort", choices=["low", "medium", "high"],
                        help="default: low for checks, medium for the Practice graders (same as the app)")
    parser.add_argument("--tags", action="store_true", help="also label corrections like the mistake journal does")
    parser.add_argument("--tone", default="casual", choices=["casual", "polite", "formal"], help="tone for messages given on the command line")
    parser.add_argument("--out", default="results.html")
    parser.add_argument("--grade", help="grader test file: `original | saved fix | tone | answer | expected` per line")
    parser.add_argument("--drill-grade", help="drill grader test file: `situation | point | example | answer | expected` per line")
    parser.add_argument("--drills", nargs="+", metavar="POINT|ORIGINAL|FIXED",
                        help="write drills for these weak points, e.g. \"不 vs 没 for past actions|我昨天不去|我昨天没去\"")
    args = parser.parse_args()

    if args.drills:
        points = [tuple(part.strip() for part in d.split("|")) for d in args.drills]
        for d in make_drills(make_client(), points):
            print(f"[{d['point']}]\n  {d['situation']}\n  e.g. {d['example']}\n")
        return
    if args.drill_grade:
        model = args.model   # the app grades drills on Sonnet (the default)
        run_drill_grade_tests(make_client(), model, args.effort or "medium", args.drill_grade)
        return

    if args.grade:
        run_grade_tests(make_client(), args.model, args.effort or "medium", args.grade)
        return

    tests = [(m, "", args.tone, [], []) for m in args.messages]
    if args.file:
        tests += read_tests(args.file)
    if not tests:
        parser.error("give a message or --file tests.txt")

    client = make_client()
    rows = []
    for message, label, tone, has, has_not in tests:
        start = time.time()
        try:
            result = check(client, args.model, args.effort or "low", message, tone)
        except (anthropic.APIError, RuntimeError) as e:
            print(f"✗ {message}\n    {e}\n")
            rows.append({"message": message, "label": label, "verdict": "failed",
                         "outcome": "", "error_text": str(e)})
            if isinstance(e, (anthropic.AuthenticationError, anthropic.PermissionDeniedError)):
                sys.exit("Stopping: check your API key.")
            continue
        seconds = time.time() - start
        verdict = result["verdict"]
        out = outcome(label, verdict)
        if out == "ok":
            problems = fix_problems(result["corrected"], has, has_not)
            if problems:
                out = "BAD FIX (" + "; ".join(problems) + ")"
        rows.append({"message": message, "label": label, "verdict": verdict, "outcome": out, "result": result})

        flag = f"   ← {out}" if out not in ("", "ok") else ""
        tone_tag = f"  [{tone}]" if tone != "casual" else ""
        print(f"{LABELS[verdict]}{tone_tag}  ({seconds:.1f}s){flag}")
        print(f"    {terminal_diff(message, result['corrected'])}")
        for c in result["changes"]:
            print(f"    {c['from'] or '—'} → {c['to'] or '—'}: {c['reason']}")
        if result["native_version"] and result["native_version"] != result["corrected"]:
            print(f"    native: {result['native_version']}")
        if args.tags and result["changes"]:
            t = tag(client, "claude-haiku-5-5", message, result, tone)   # the app labels on Haiku
            print(f"    topic: {t['topic']}")
            for label in t["labels"]:
                print(f"    [{label['type']}] {label['point']}")
        print()

    if args.file:
        out_path = HERE / args.out
        write_html(rows, args.model, out_path)
        labeled = [r for r in rows if r["outcome"]]
        if labeled:
            passed = sum(r["outcome"] == "ok" for r in labeled)
            print(f"{passed}/{len(labeled)} as expected")
        print(f"Open the red/green view:  open {out_path.name}")


if __name__ == "__main__":
    main()
