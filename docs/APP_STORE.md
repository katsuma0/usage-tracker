# Shipping to the Mac App Store

The code side is ready. What's left needs your Apple account, and no amount of code can do it for you.

## What's already done

- A sandboxed `AppStore` build configuration with its own scheme, `UsageTracker AppStore`.
- Entitlements limited to the sandbox, read-only access to folders you pick, and bookmarks to remember them. No network entitlement.
- Hardened Runtime on.
- App icon in every macOS size.
- A privacy manifest that declares no tracking and no collected data.
- The export compliance key, so App Store Connect won't ask about encryption.
- A sample data switch in Settings, so App Review can see the app working on a Mac with no AI tools installed.
- No Anthropic, OpenAI or Google name in the app's name or icon.

## What you have to do

1. **Join the Apple Developer Program** if you haven't. It's $99 a year.
2. **Pick a bundle ID you own.** The project uses `com.katsuma.UsageTracker`. Change `PRODUCT_BUNDLE_IDENTIFIER` in the target's build settings if you want something else, then register it at developer.apple.com.
3. **Set your team.** In Xcode, select the UsageTracker target, open Signing & Capabilities, choose the AppStore configuration and pick your team.
4. **Test the sandboxed build.** Select the `UsageTracker AppStore` scheme and run it. Connect each tool's folder and confirm your numbers appear. This is the one build nobody has run yet, so don't skip it.
5. **Create the app in App Store Connect.** "Usage Tracker" is probably taken as a store name, so have a backup ready. The name in the store can differ from the name under the icon.
6. **Take screenshots.** Turn on "Show sample data" first so your real usage stays private. You need at least one at 1280x800 or 1440x900 or larger.
7. **Host the privacy policy.** App Store Connect wants a URL. The `PRIVACY.md` file on GitHub works.
8. **Archive and upload.** With the `UsageTracker AppStore` scheme selected, choose Product, Archive, then Distribute App, then App Store Connect.
9. **Fill in the privacy questionnaire.** The honest answer is "Data Not Collected".
10. **Submit for review** with the notes below.

## Store listing

**Subtitle** (30 characters max)

> Use your whole AI plan

**Promotional text**

> You paid for the whole plan. See whether you'll actually use it before the reset.

**Description**

> You pay for an AI plan with limits that reset on a clock. Use too little and you've wasted money. Use too much and you're locked out when you need it. Usage Tracker sits in your menu bar and tells you which way you're heading.
>
> For every limit it shows how much you've used, when it resets, and where you'll land at your current pace. If you're behind, it tells you the burn rate that gets you to zero. If you're ahead, it tells you how long before the reset you'll hit the wall.
>
> It works with Claude Code, Codex and Gemini CLI by reading the usage logs those tools already keep on your Mac. You choose which folders it can see.
>
> What you get:
> - Session and weekly limits for each tool, with a clear pace verdict
> - Token counts per model: input, output and cache
> - A weekly token budget for tools that don't report limits
> - A menu bar readout you can check at a glance
>
> Your data never leaves your Mac. The app has no network access, no account and no tracking.
>
> Usage Tracker is an independent app. It isn't affiliated with Anthropic, OpenAI or Google.

**Keywords** (100 characters max)

> ai,usage,limit,tokens,quota,tracker,menu bar,codex,gemini,coding,developer,rate limit,budget

**Category**: Developer Tools

## Notes for App Review

Paste this into the review notes field:

> Usage Tracker is a menu bar app. After launch, look for its gauge icon in the menu bar. There's no Dock icon and no main window.
>
> The app reads local usage logs written by AI coding command line tools (Claude Code, Codex, Gemini CLI). Your test Mac probably doesn't have these tools, so the app includes sample data: click the menu bar icon, click the gear, and turn on "Show sample data".
>
> The app asks for folder access through the standard open panel when you click "Connect". It needs read-only access to those folders to read usage logs. It has no network access and collects no data.
>
> To quit, open Settings from the gear icon and click Quit.

## Where review could push back

- **Third party names.** The app describes which tools it works with, which is normally fine. If review objects, cut the tool names from the description first and keep them in the app.
- **"Limited functionality."** A menu bar utility is a legitimate app, and the sample data switch exists so reviewers can see that. Point to it in your reply if this comes up.
- **Folder access.** Review may ask why the app needs it. The answer is in the notes above.
