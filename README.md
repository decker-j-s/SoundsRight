# SoundsRight

*(The code, folders and Xcode project still use the earlier working name, AccuracyKeyboard.)*

**An iPhone keyboard and Mac app that check my Mandarin text messages before I send them, plus an iPhone app that turns my mistakes into practice.**

I'm learning Mandarin (3rd-year university Chinese plus a summer in Beijing). My texts were usually understandable but often 不太自然 ("not quite natural"), and nobody corrects you mid-conversation. So I built a tool that does: type a message, tap **Check**, and see exactly what a native speaker would change, as tracked changes with pinyin and a short reason, while keeping as many of my own words as possible.

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/iphone-fix.png" width="240" alt="Keyboard correcting 不 to 没 with pinyin and a reason"></td>
    <td align="center"><img src="docs/screenshots/iphone-native.png" width="240" alt="Keyboard correcting 兴奋 to 期待, with a native-speaker version"></td>
    <td align="center"><img src="docs/screenshots/iphone-natural.png" width="240" alt="Keyboard showing 很自然 for a message that's already natural"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>A mistake</b>: 不 → 没, with pinyin and why</sub></td>
    <td align="center"><sub><b>A word choice</b>: 兴奋 → 期待, plus how a native speaker would say it</sub></td>
    <td align="center"><sub><b>Already natural</b>: it stays quiet</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/mac-checker.png" width="520" alt="Mac Accuracy Checker window fixing word order: 明年 moves before 去中国"><br>
  <sub><b>Mac</b>: press ⌃⌥C in any app. Here it fixes word order (time words go before the verb).</sub>
</p>

## What it does

- **Three verdicts:** ✓ natural (no changes), 不太自然 (small fix), 有错 (real mistake), plus 看不懂 when a message doesn't make sense, instead of guessing
- **Tracked changes:** deletions in red strikethrough, additions in green, on a character-level diff
- **Each change explained:** `不 (bù) → 没 (méi)`: *Use 没, not 不, for things that didn't happen in the past.*
- **Fill in the gaps:** type English where you don't know the word (我想 sign up 这个课) and it suggests the Chinese (报名, bàomíng), without leaving the conversation for a translator. English words & phrases people normally mix into texts (OK, call, app names) are left alone
- **Replace / Undo:** swap the fix into the message box, or put the original back
- **👎:** mark a result as wrong and say why (already fine, wrong meaning, still sounds off, bad explanation). Shown only if you share your checks
- **Native version:** how a native speaker might phrase it, with pinyin and a "Use this" button
- **Tone switch: Casual · Polite · Formal.** Casual is texting friends. Polite is for a teacher, boss, or someone older: it catches 你 → 您, blunt requests, and missing apologies, without assuming who you're writing to. Formal is for emails. Plain sentences stay ✓ in every tone; only what's actually too casual gets fixed
- **Listen:** speaker buttons read the sentence aloud with the built-in Mandarin voice

### iPhone: custom keyboard
Type with Apple's Chinese keyboard as usual, tap 🌐 to switch to SoundsRight, tap **Check**. Works inside iMessage, WeChat, or any app with a text field.

### Mac: Accuracy Checker
Press **⌃⌥C** in any app's message box. A floating window shows the result; **Return** replaces the message, **Esc** closes. Also available from right-click › Services.

### iPhone app: Journal and Practice

<p align="center">
  <img src="docs/screenshots/iphone-journal.png" width="240" alt="Journal showing the most common mistake, a Practice this button, and recent corrections"><br>
  <sub><b>The Journal</b>: the mistake to watch for, then recent corrections (sample data)</sub>
</p>

- **Journal:** every correction is saved on the device and labeled by mistake type, so the app can show what I get wrong most (e.g. *不 vs 没 for past actions*, *time words go before the verb*), the English words I had to look up, and recent fixes. Tap a word for a short explanation with pinyin
- **Redo your mistakes:** my most common past mistakes come back as blank prompts; I rewrite the message and it's graded (对 / 不太对 / 错) on whether the mistake is fixed and the result sounds natural
- **Say it naturally:** short English situations built around my weak points ("text your friend that you didn't go to class yesterday"); I answer in Chinese and get graded, plus how a native speaker would often say it

## How it works

```
message
   │
   ▼
my server (Cloudflare Worker)        adds the prompt + API key
   │
   ▼
Claude API (claude-sonnet-5-5)       answers in structured JSON:
   │                                 { verdict, corrected,
   │                                   changes[{from, to, reason}],
   │                                   native_version }
   ▼
Swift character diff                 original vs corrected
   │
   ▼
red/green view + pinyin
```

Design decisions I made along the way:

- **The diff is computed in Swift, not by the model.** The model only returns the corrected sentence and reasons; the red/green view comes from Swift's `difference(from:)`, so what you see always matches what Replace inserts.
- **Staying quiet beats over-correcting.** The prompt prioritizes leaving natural messages alone, and a guardrail treats "natural" or "corrected == original" as ✓ no matter what else the model returns. It checks for 看不懂 first, so a message the model can't fix is never shown as ✓. My test set tracks *false alarms* (natural messages that got changed) separately from missed mistakes.
- **Minimal edits at my level.** Corrections keep my words and grammar level; more idiomatic phrasing goes in the separate "native version".
- **Structured outputs instead of forced tool use**, so the same code works across models.
- **A server between the apps and Claude.** The apps send only the task and the message; a small Cloudflare Worker (TypeScript) adds the prompt and the API key, so no key ships inside the app, and a prompt change goes live for every device with one deploy, no app update. The endpoints, limits and errors are documented in [docs/API.md](docs/API.md).
- **The model was chosen by test, not by guess.** I ran Claude Sonnet at low effort head-to-head against Haiku at medium on 50 fresh messages plus the test set: Sonnet got every one right at about 1.7 s per check; Haiku missed 10 of 70 real mistakes and was slower in the worst case.
- **The answer is checked against itself.** Each change card's `from → to` is applied to the original and compared with the corrected sentence; if they don't match, it asks again once, so the explanation never describes a different fix than the one shown.
- **Labeling is a separate request.** Tagging mistakes for the journal inside the main check made it slightly more likely to "fix" natural messages, so the check stays tag-free and a second request labels the correction afterwards.
- **One shared core, two apps.** The Mac app links to the iPhone keyboard's prompt, API client, result model and diff (symlinks), so prompt or model changes apply to both. Only the UI is platform-specific.
- **Privacy:** the API is only called when I tap Check or press the shortcut, never automatically.

### Testing the prompt
`check.py` runs the exact same prompt and JSON schema against a labeled test set (`tests.txt`, each line `message | natural`, `message | fix`, or `message | unclear`, optionally with a tone: `message | fix | polite`) and writes an HTML report with the red/green view. A fix test can also check the fix itself: `| has: 订` (the corrected message must contain it) and `| not: 想念` (must not). I used it to tune the prompt and to choose the model and effort level (now 58/58, about 1.5 s per check). The practice graders have their own test sets (`grade-tests.txt`, `drill-grade-tests.txt`).

```bash
python3 check.py --file tests.txt                 # run the test set
python3 check.py "我昨天不去学校"                   # check one message
python3 check.py --file tests.txt --model claude-sonnet-5-5
```

## Built with

Swift · SwiftUI · iOS custom keyboard extension (`UIInputViewController`) · App Groups · AppKit (global hotkey, Services, Accessibility) · Swift Package Manager · Claude API · TypeScript · Cloudflare Workers · Cloudflare D1 · Python

## Project layout

| Path | What it is |
|---|---|
| `Keyboard/` | iPhone keyboard extension: UI (`CheckView.swift`), controller, and the shared core |
| `Keyboard/*.md` | The prompts (check, labeling, word explanations, grading, practice), built into the server |
| `Keyboard/ClaudeClient.swift` | Requests to the server and the JSON schemas |
| `Keyboard/Journal.swift` | Saves and labels corrections for the journal |
| `AccuracyKeyboard/` | The iPhone app: Journal and Practice |
| `Server/` | The Cloudflare Worker between the apps and Claude |
| `docs/API.md` | How to call the server: endpoints, limits, errors and an example |
| `Keyboard/Diff.swift` | Character diff and pinyin |
| `Mac/` | Accuracy Checker (macOS), built with SwiftPM via `Mac/build.sh` |
| `check.py`, `tests.txt` | Prompt test harness and labeled test sets |

## Running it yourself

You need a Mac with Xcode, an iPhone, a [Claude API key](https://console.anthropic.com), a free Cloudflare account, and Node.js.

1. **Server:** in `Server/`:
   1. Run `npm install`.
   2. Run `npx wrangler d1 create accuracy-keyboard` to make your own database, and replace the `database_id` in `wrangler.toml` with the ID it prints.
   3. Run `npx wrangler d1 execute accuracy-keyboard --remote --file schema.sql` to create the tables.
   4. Run `npx wrangler secret put ANTHROPIC_API_KEY` (paste the key at the prompt) and `npx wrangler secret put APP_TOKEN` (any long random password).
   5. Run `npm run deploy`. It prints the server's address.
2. `cp Secrets.swift.example Keyboard/Secrets.swift` and fill in that address and the same app token (the file is gitignored).
3. **iPhone:** open `AccuracyKeyboard.xcodeproj`, select your team and device, press ▶. Then Settings › General › Keyboard › Keyboards › Add **SoundsRight** and turn on **Allow Full Access** (needed to reach the server).
4. **Mac:** `./Mac/build.sh`, then allow **Accuracy Checker** in System Settings › Privacy & Security › Accessibility.

After editing a prompt, run `npm run deploy` in `Server/` again; the apps don't need rebuilding.

## What it would take to ship it to other learners

I built this for myself, but most language learners have the same gap: texts that are understandable but not natural, and nobody correcting them mid-conversation.

**Done:**

- **Daily limits** per device and overall on the server, so no single user can run up the bill
- **Onboarding** that explains the keyboard and Full Access in plain words
- **Privacy:** a public privacy policy, sharing that's off unless you turn it on, and a "Delete my data" button
- **TestFlight:** the app installs and updates through Apple's beta testing, with only me testing so far

**Left:**

- **A basic typing layout:** App Review requires a keyboard to let you type, not just check
- **App Attest,** so the server only accepts requests from the real app
- **Other languages:** the prompts and a few small text rules are Mandarin-specific; most of the diff, UI and server isn't

## Roadmap

- Typing layout inside the keyboard, so checks happen without switching keyboards
- A texting role-play in Practice, built around my weak topics

---

Built with help from [Claude Code](https://claude.com/claude-code).
