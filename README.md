# Usage Tracker

A macOS menu bar app that tells you whether you're going to use all of your Claude plan before it resets. Unused quota is money you already spent, so the app is blunt about it.

## What you get

- **Every limit on your account**: the current 5 hour session, the weekly cap, and any model specific weekly cap such as Fable. Each one shows percent used, time until reset, and where you'll land if you keep your current pace.
- **A pace verdict**: on pace, leaving quota on the table (with the burn rate you need to fix it), or about to hit the wall early. The tick on each bar marks where an even pace would put you.
- **Token counts**: input, output, cache write and cache read, per model, for the current session, today, or the week.
- **A menu bar readout**: the percent for your running session, or the week if you're idle. A tortoise means you're behind, a hare means you're burning too fast.

## Run it

You need Xcode 16 or newer and macOS 14 or newer. Open `UsageTracker.xcodeproj` and press Run, or run the tests from a terminal:

```bash
xcodebuild test -project UsageTracker.xcodeproj -scheme UsageTracker -destination 'platform=macOS'
```

## Where the numbers come from

- **Limits** come from Anthropic, using the login Claude Code already stores in your Keychain. The app only reads that login. It never refreshes or rewrites it, so if it expires, open Claude Code once and it renews itself. The token goes to `api.anthropic.com` and nowhere else.
- **Tokens** come from Claude Code's transcripts in `~/.claude/projects`. That means token counts cover Claude Code on this Mac only. Chats on claude.ai and other devices still count toward your limits, they just don't show up in the token table.

## Things you should know

- The usage endpoint is undocumented. Anthropic can change it whenever it likes, and it rate limits hard, so the app checks every 5 minutes and backs off when told to.
- If a limit looks wrong or goes missing, hit "Copy raw response" in the footer and look at what Anthropic actually sent.
- The app isn't sandboxed. It can't be, because it reads Claude Code's files and Keychain entry.
