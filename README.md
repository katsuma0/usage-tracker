# Usage Tracker

A macOS menu bar app that tells you whether you're going to use all of your AI plan before it resets. Unused quota is money you already spent, so the app is blunt about it.

It reads Claude Code, Codex and Gemini CLI. Everything happens on your Mac.

## What you get

- **Every limit, per tool**: session and weekly windows with percent used, time until reset, and where you'll land if you keep your current pace.
- **A pace verdict**: on pace, leaving quota on the table (with the burn rate you need to fix it), or about to hit the wall early. The tick on each bar marks where an even pace would put you.
- **Token counts**: input, output, cache write and cache read, per model, for the last 5 hours, today, or the last 7 days.
- **A menu bar readout**: the percent for whichever window expires soonest. A tortoise means you're behind, a hare means you're burning too fast.
- **Your own budget**: for tools that won't share their limits, set a weekly token budget and get the same pace verdict.

## Where the numbers come from

| Tool | Tokens | Limits |
| --- | --- | --- |
| Claude Code | Transcripts in `~/.claude/projects` | Status line link (see below), or your Claude Code login in the direct build |
| Codex | Rollouts in `~/.codex/sessions` | The same rollouts. Codex writes its limits down. |
| Gemini CLI | Chat recordings in `~/.gemini/tmp` | None available, so use a weekly budget |

Only tools running on this Mac show up in the token table. Chats in a browser or on another device still count toward your plan limits, they just leave no local trail.

### Linking Claude Code limits

Claude Code hands your session and weekly percentages to its status line. Open Settings in the app, hit "Copy setting", and paste it into `~/.claude/settings.json`. From then on, every Claude Code reply refreshes your limits. This is the documented route, and it's the only one the App Store build uses.

## Two builds, one project

- **UsageTracker** scheme: the direct build. Not sandboxed. It can also read your Claude Code login from the Keychain to fetch live limits, including model specific ones such as Fable. It only reads that login and never renews or rewrites it.
- **UsageTracker AppStore** scheme: the Mac App Store build. Sandboxed, no network access at all, and it reads a tool's folder only after you pick it. The login reader isn't compiled in.

## Build and test

You need Xcode 16 or newer and macOS 14 or newer.

```bash
xcodebuild test -project UsageTracker.xcodeproj -scheme UsageTracker -destination 'platform=macOS'
```

The parsing and pace logic also builds without Xcode, on macOS or Linux:

```bash
swift test
```

Shipping to the App Store? Read [docs/APP_STORE.md](docs/APP_STORE.md).

## Things you should know

- Log formats belong to the tools, not to this app. When one of them changes its format, a parser here needs a fix.
- The direct build's live Claude check uses an undocumented endpoint that rate limits hard. The app asks every 5 minutes and backs off when told to.
- Usage Tracker is an independent app. It isn't affiliated with Anthropic, OpenAI or Google.
