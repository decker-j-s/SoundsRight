#!/usr/bin/env python3
"""The learner-text dataset: every message we have, with every judgment of it.

The data itself is NOT in this repo (real private texts). It lives in
../data/examples.jsonl, one message per line (JSON). This script only
reads sources and adds them to that file.

    python3 data.py import tests.txt
    python3 data.py import ~/Library/Application\\ Support/AccuracyKeyboard/journal.json
    python3 data.py import ../native-check-sheet.xlsx                # the texts, no answers
    python3 data.py import ../answers/请帮我看看中文短信_阿姨.xlsx --by 阿姨   # a native's answers
    python3 data.py inbox                       # checks saved on the server (sharing on)
    python3 data.py stats
    python3 data.py show 很满足

Importing the same file twice adds nothing new, so it's always safe to rerun.

One record = one message:
    id         "m0001", never changes
    message    the text exactly as written
    tone       casual / polite / formal
    origin     sent     = the learner really sent it to someone
               written  = a learner wrote it for testing (e.g. from a scenario)
               made_up  = written by Claude/us as a test case, not by a learner
               native   = written by a native speaker (e.g. the 情景 tab)
               unknown
    context    the scenario or conversation, if known
    split      test  = NEVER train on it, only use it to score models
               train = may be used for training (if consent allows)
               Decided once when the message is added, never changed.
    group      practice = we may look at it and tune the prompt on it
               score    = kept aside: only used to measure how good the keyboard is.
                          Don't read these one by one or fix the prompt because of them.
               New messages are split about half and half. A message can move from
               score to practice (once it's in the prompt or tests.txt), never back.
    sources    where it came from (file + row)
    judgments  every answer anyone gave, newest last:
        by        native:阿姨 / jacob / claude / user
        quality   gold   = a native speaker judged it
                  silver = a learner checked it, or the user accepted it
                  raw    = Claude's answer only
        verdict   natural / not_natural / error / unclear,
                  or "fix" (needs a change; tests.txt doesn't say which kind)
        corrected the fixed message (when not natural)
        has, not  must / must-not contain (tests.txt)
        changes   Claude's cards [{from, to, reason}]
        model, prompt_version   which model and prompt (Claude answers)
        feedback  the learner tapped 👎: wrong / already_fine / wrong_meaning /
                  still_off / bad_reason / missed
        note, date
    user_action  later, from logging: replace / undo / native / ignored
"""

import hashlib
import json
import os
import sys
from datetime import date, datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("DATASET", HERE.parent / "data" / "examples.jsonl"))   # outside the git repo on purpose
SKIP = HERE.parent / "data" / "skip.txt"         # messages that are our own tests, not real use
# After every save, a copy goes to iCloud Drive, so the data survives if this Mac dies.
# (It's not in git on purpose, and Time Machine only runs when the drive is plugged in.)
BACKUP = Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/AccuracyKeyboard data backup"

SHEET_VERDICTS = {"自然": "natural", "不太自然": "not_natural", "有错": "error", "看不懂": "unclear"}
TEST_VERDICTS = {"natural": "natural", "fix": "fix", "unclear": "unclear"}


# ---------- loading and saving ----------

def load():
    if not DATA.exists():
        return []
    return [json.loads(line) for line in DATA.read_text(encoding="utf-8").splitlines() if line.strip()]


def save(records):
    protect_score(records)
    DATA.parent.mkdir(parents=True, exist_ok=True)
    text = "\n".join(json.dumps(r, ensure_ascii=False) for r in records) + "\n"
    DATA.write_text(text, encoding="utf-8")
    if "DATASET" not in os.environ and BACKUP.parent.exists():   # skip for scratch test copies
        BACKUP.mkdir(exist_ok=True)
        (BACKUP / "examples.jsonl").write_text(text, encoding="utf-8")
        if SKIP.exists():
            (BACKUP / "skip.txt").write_text(SKIP.read_text(encoding="utf-8"), encoding="utf-8")


def skipped():
    if not SKIP.exists():
        return set()
    return {l.strip() for l in SKIP.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")}


TEST_SET_SIZE = 300   # fill the test set first: scoring models needs it long before training does


def pick_split(message, from_tests, tests_so_far):
    """tests.txt is already our scoring set. Until the test set has 300
    messages, everything goes to it. After that, about 3 in 10, picked from
    the text itself. Stored once, never changed."""
    if from_tests or tests_so_far < TEST_SET_SIZE:
        return "test"
    return "test" if int(hashlib.sha256(message.encode()).hexdigest(), 16) % 10 < 3 else "train"


def letters(text):
    """Only the letters and digits, so 你好！ and 你好 count as the same message."""
    return "".join(c for c in text.lower() if c.isalnum())


def tuned_text():
    """What the prompt was written or tested with: prompt.md and tests.txt."""
    files = [HERE / "Keyboard" / "prompt.md", HERE / "tests.txt"]
    return "\n".join(letters(line) for f in files for line in f.read_text(encoding="utf-8").splitlines())


def pick_group(message):
    """About half practice, half score, picked from the text itself, so
    nobody chooses and importing it again gives the same answer."""
    half = int(hashlib.sha256(("group:" + letters(message)).encode()).hexdigest(), 16) % 2
    return "score" if half else "practice"


def protect_score(records):
    """Moves a message out of the score group if we've already tuned on it: it's
    in the prompt or tests.txt, or practice has the same text with other punctuation."""
    tuned = tuned_text()
    practice = {letters(r["message"]) for r in records if r["group"] == "practice"}
    for r in records:
        if r["group"] != "score":
            continue
        key = letters(r["message"])
        if key in practice or key in tuned:
            r["group"] = "practice"
        else:
            r["split"] = "test"   # never train on anything we score with


class Dataset:
    def __init__(self):
        self.records = load()
        # Everything from before 2026-12-31 was already used to tune the prompt.
        for r in self.records:
            r.setdefault("group", "practice")
        self.by_message = {r["message"]: r for r in self.records}
        self.added_messages = 0
        self.added_judgments = 0

    def get(self, message, tone="casual", origin="unknown", context=None, from_tests=False):
        message = message.strip()
        r = self.by_message.get(message)
        if r is None:
            r = {"id": f"m{len(self.records) + 1:04d}", "message": message, "tone": tone,
                 "origin": origin, "context": context, "split": pick_split(message, from_tests, sum(1 for x in self.records if x["split"] == "test")),
                 "group": "practice" if from_tests else pick_group(message),
                 "added": date.today().isoformat(), "sources": [], "judgments": [], "user_action": None}
            self.records.append(r)
            self.by_message[message] = r
            self.added_messages += 1
        else:
            # Better information wins: a known origin over "unknown", a real text over a test case.
            rank = ["unknown", "made_up", "written", "native", "sent"]
            if rank.index(origin) > rank.index(r["origin"]):
                r["origin"] = origin
            if context and not r["context"]:
                r["context"] = context
            if from_tests:
                r["split"] = "test"   # never train on anything we score with
        return r

    def add_source(self, r, source):
        if source not in r["sources"]:
            r["sources"].append(source)

    def add_judgment(self, r, judgment):
        """Adds it unless the same person already gave this same answer."""
        # "or None": an empty answer and a missing one count as the same.
        # A native's date is only the day we imported the sheet, so it doesn't count:
        # importing the same sheet again on another day must add nothing.
        key = lambda j: (j.get("by"), j.get("verdict"), j.get("corrected") or None,
                         None if str(j.get("by")).startswith("native:") else j.get("date"))
        if any(key(j) == key(judgment) for j in r["judgments"]):
            return
        r["judgments"].append({k: v for k, v in judgment.items() if v not in (None, [], "")})
        self.added_judgments += 1


# ---------- importers ----------

def import_tests(ds, path):
    for n, line in enumerate(Path(path).read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = [p.strip() for p in line.split("|")]
        message, label = parts[0], parts[1]
        tone, has, must_not = "casual", [], []
        for p in parts[2:]:
            if p in ("polite", "formal", "casual"):
                tone = p
            elif p.startswith("has:"):
                has = [x.strip() for x in p[4:].split(",") if x.strip()]
            elif p.startswith("not:"):
                must_not = [x.strip() for x in p[4:].split(",") if x.strip()]
        r = ds.get(message, tone=tone, from_tests=True)
        ds.add_source(r, f"tests.txt:{n}")
        ds.add_judgment(r, {"by": "jacob", "quality": "silver", "verdict": TEST_VERDICTS[label],
                            "has": has, "not": must_not, "date": None})


def import_journal(ds, path):
    skip = skipped()
    for e in json.loads(Path(path).read_text(encoding="utf-8")):
        if e["original"].strip() in skip:
            continue
        r = ds.get(e["original"], tone=e.get("tone", "casual"), origin="sent")
        ds.add_source(r, f"journal:{e['id'][:8]}")
        ds.add_judgment(r, {"by": "claude", "quality": "raw", "verdict": e["verdict"],
                            "corrected": e["corrected"],
                            "changes": [{"from": i["from"], "to": i["to"], "reason": i["reason"]} for i in e["items"]],
                            # The journal didn't save which model/prompt answered. Sonnet has
                            # done checks since 2026-12-06; before that it was Haiku.
                            "model": "claude-sonnet-5-5" if e["date"] >= "2026-12-06" else "claude-haiku-5-5",
                            "prompt_version": None, "date": e["date"][:10]})


def import_sheet(ds, path, by):
    import openpyxl
    wb = openpyxl.load_workbook(path)
    name = Path(path).name

    # The short sheet for more native speakers has a 关于你 tab, where they say
    # whether we may use their answers. Without a yes, nothing is imported.
    # Its sentences are test cases, not texts the learner really sent (one that
    # really was sent is already in the library and keeps its own origin).
    short = "关于你" in wb.sheetnames
    # Some copies add English to the choices ("可以 yes", "有错 wrong") and pinyin
    # on a second line under the message. Only the Chinese counts.
    choice = lambda v: (str(v or "").split() or [""])[0]
    if short and by and choice(wb["关于你"]["B4"].value) != "可以":
        sys.exit(f"{name}: they haven't said 可以 to using their answers (关于你 tab). Ask them first.")

    for row in wb["我的短信"].iter_rows(min_row=3, values_only=True):
        number, message, verdict, fix, note = (list(row) + [None] * 5)[:5]
        if not message or number == "例":
            continue
        if short:
            message = str(message).split("\n")[0]
        written = note and "新写的" in str(note)
        r = ds.get(str(message), origin="made_up" if short else "written" if written else "sent")
        ds.add_source(r, f"{name}#{number}")
        if by and verdict:
            ds.add_judgment(r, {"by": f"native:{by}", "quality": "gold",
                                "verdict": SHEET_VERDICTS.get(choice(verdict), choice(verdict)),
                                "corrected": str(fix).strip() if fix else None,
                                "note": str(note).strip() if note and not written else None,
                                "date": date.today().isoformat()})

    # 情景: the native speaker writes the text themselves. A natural example by definition.
    if by and "情景" in wb.sheetnames:
        for row in wb["情景"].iter_rows(min_row=3, values_only=True):
            number, scene, text, note = (list(row) + [None] * 4)[:4]
            if not text:
                continue
            r = ds.get(str(text), origin="native", context=str(scene))
            ds.add_source(r, f"{name}:情景#{number}")
            ds.add_judgment(r, {"by": f"native:{by}", "quality": "gold", "verdict": "natural",
                                "note": str(note).strip() if note else None,
                                "date": date.today().isoformat()})


def import_inbox(ds):
    """Pulls checks from the server's database (the "inbox") with wrangler.
    Only devices with sharing on are in there. Each becomes a raw Claude
    judgment, with the model, prompt version and what the user did next."""
    rows = query_server("SELECT id, created, device, model, prompt_version, user, answer, action, feedback FROM checks "
                        "WHERE task = 'check' AND answer IS NOT NULL ORDER BY created")
    skip = skipped()
    for row in rows:
        user, tone = row["user"], "casual"
        if user.startswith("[tone: "):                     # polite/formal checks start with a tone line
            first, _, user = user.partition("\n")
            tone = first[len("[tone: "):-1]
        if user.strip() in skip:
            continue
        answer = json.loads(row["answer"])
        r = ds.get(user, tone=tone, origin="sent")
        ds.add_source(r, f"inbox:{row['id'][:8]}")
        if row["action"] and not r["user_action"]:
            r["user_action"] = row["action"]
        # Older imports didn't save the device; fill it in so deletion works for them too.
        for j in r["judgments"]:
            if j.get("date") == row["created"] and not j.get("device"):
                j["device"], j["check_id"] = row["device"], row["id"]
        ds.add_judgment(r, {"by": "claude", "quality": "raw", "verdict": answer.get("verdict"),
                            "device": row["device"], "check_id": row["id"],
                            "corrected": answer.get("corrected"), "changes": answer.get("changes"),
                            "model": row["model"], "prompt_version": row["prompt_version"],
                            "user_action": row["action"], "date": row["created"]})
        # The library's copy of this check (just added, or from an earlier import).
        j = next((j for j in r["judgments"] if j.get("check_id") == row["id"]), None)
        if not j:
            continue
        # 👎: keep the reason (it can arrive after an earlier import, or be taken
        # back). It's only the learner's opinion, so the verdict stays Claude's,
        # but an answer they called wrong can't count as accepted.
        # (Except "bad_reason": there the fix was fine, only its explanation wasn't.)
        rejected = row["feedback"] not in (None, "bad_reason")
        if row["feedback"]:
            j["feedback"] = row["feedback"]
            if rejected and j["quality"] == "silver":
                j["quality"] = "raw"
                j.pop("note", None)
        else:
            j.pop("feedback", None)
        # Replace means the learner accepted the fix: that answer becomes silver.
        if row["action"] in ("replace", "native") and not rejected:
            if j["quality"] == "raw":
                j["quality"] = "silver"
                j["note"] = f"user tapped {'Use native' if row['action'] == 'native' else 'Replace'}"
    print(f"Read {len(rows)} saved checks from the inbox.")
    apply_deletions(ds)


def query_server(sql):
    """Runs a read-only SQL query on the server's database with wrangler."""
    import subprocess
    result = subprocess.run(["npx", "wrangler", "d1", "execute", "accuracy-keyboard", "--remote", "--json",
                             "--command", sql], cwd=HERE / "Server", capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit("Couldn't read the server's database:\n" + result.stderr[-800:])
    return json.loads(result.stdout)[0]["results"]


def apply_deletions(ds):
    """Someone tapped Delete my data: the server already deleted their checks.
    Remove the copies in the library too: every answer from that device, and
    any message that only came from it."""
    gone = {row["device"] for row in query_server("SELECT device FROM deletions")}
    if not gone:
        return
    removed = 0
    for r in ds.records:
        mine = [j for j in r["judgments"] if j.get("device") in gone]
        if not mine:
            continue
        ids = {j.get("check_id", "")[:8] for j in mine}
        r["judgments"] = [j for j in r["judgments"] if j.get("device") not in gone]
        r["sources"] = [s for s in r["sources"] if not (s.startswith("inbox:") and s[6:] in ids)]
        if not any(j.get("user_action") for j in r["judgments"]):
            r["user_action"] = None
        removed += len(mine)
    before = len(ds.records)
    ds.records = [r for r in ds.records if r["sources"]]   # nothing else ever had it: remove the message
    ds.by_message = {r["message"]: r for r in ds.records}
    print(f"Deletion requests: removed {removed} answers and {before - len(ds.records)} messages.")


# ---------- reading the data ----------

QUALITY_ORDER = {"gold": 0, "silver": 1, "raw": 2}


def best(r):
    """The answer we trust most: gold over silver over raw, newest wins ties."""
    if not r["judgments"]:
        return None
    return sorted(r["judgments"], key=lambda j: (QUALITY_ORDER[j["quality"]], -r["judgments"].index(j)))[0]


def disagree(r):
    """Natives who gave different verdicts on the same message."""
    gold = {j["verdict"] for j in r["judgments"] if j["quality"] == "gold"}
    return len(gold) > 1


def stats(ds):
    rs = ds.records
    print(f"{len(rs)} messages, {sum(len(r['judgments']) for r in rs)} judgments   ({DATA})")
    count = lambda f: {k: sum(1 for r in rs if f(r) == k) for k in sorted({f(r) for r in rs}, key=str)}
    print("  best label:", count(lambda r: best(r)["quality"] if best(r) else "none"))
    print("  origin:    ", count(lambda r: r["origin"]))
    print("  split:     ", count(lambda r: r["split"]))
    gold = lambda g: sum(1 for r in rs if r["group"] == g and best(r) and best(r)["quality"] == "gold")
    print("  group:     ", count(lambda r: r["group"]),
          f"  (native-judged: {gold('practice')} practice, {gold('score')} score)")
    print("  verdict:   ", count(lambda r: best(r)["verdict"] if best(r) else "none"))
    down = [(r["id"], j["feedback"]) for r in rs for j in r["judgments"] if j.get("feedback")]
    if down:
        print(f"  marked wrong by the learner ({len(down)}):", ", ".join(f"{i} {f}" for i, f in down))
    d = [r for r in rs if disagree(r)]
    if d:
        print(f"  natives disagree on {len(d)}:", ", ".join(r["id"] for r in d))


def show(ds, text):
    for r in ds.records:
        if text in r["message"] or text == r["id"]:
            if r["group"] == "score":
                print(f"{r['id']} is in the score group. If you change the prompt because of it, add it to tests.txt.")
            print(json.dumps(r, ensure_ascii=False, indent=2))


def main():
    args = sys.argv[1:]
    if not args or args[0] not in ("import", "inbox", "stats", "show"):
        print(__doc__)
        return
    ds = Dataset()
    if args[0] == "import":
        path = args[1]
        by = args[args.index("--by") + 1] if "--by" in args else None
        if path.endswith(".xlsx"):
            import_sheet(ds, path, by)
        elif path.endswith(".json"):
            import_journal(ds, path)
        else:
            import_tests(ds, path)
        save(ds.records)
        print(f"Added {ds.added_messages} new messages and {ds.added_judgments} judgments.")
        stats(ds)
    elif args[0] == "inbox":
        import_inbox(ds)
        save(ds.records)
        print(f"Added {ds.added_messages} new messages and {ds.added_judgments} judgments.")
        stats(ds)
    elif args[0] == "stats":
        stats(ds)
    elif args[0] == "show":
        show(ds, args[1])


if __name__ == "__main__":
    main()
