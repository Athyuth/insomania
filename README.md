<div align="center">

<img src="docs/icon.png" width="180" alt="A sleepy white cat lying down with half-open eyes">

# Insomania 😼

**You sleep. Your Mac doesn't.**

A tiny menu bar cat that keeps your Mac awake while your long jobs run,<br>
locks the door, turns the lights off, and waits up for you.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111111)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-only-orange)
![Swift](https://img.shields.io/badge/Swift-no%20Xcode%20needed-F05138)
![Naps](https://img.shields.io/badge/naps-zero-ffb81c)

<img src="docs/panel.png" width="640" alt="Insomania’s Liquid Glass panel, ready on the left and running on the right">

</div>

## 🌙 Why?

Overnight builds, downloads, agents, renders… they stop when your Mac dozes off. Leaving the screen on with the brightness at zero keeps them going, but the display is still on. Insomania keeps the **Mac** awake and lets the **screen** sleep.

## 🐾 What the cat does

1. Waits a few seconds, so you can get your hand off the trackpad.
2. Locks your Mac.
3. Turns the display off.
4. Keeps everything running for as long as you asked.
5. Clocks off the moment you unlock. Good kitty.

## 🎛️ The buttons

No paragraphs, just icons. Hover over one and the cat tells you what it is.

| Button | What it does |
|:---:|---|
| ⏲️ | **Start after**: now, or up to 5 minutes |
| ⏳ | **Run for**: 30 minutes to 24 hours, or ∞ |
| 🔋 | **Battery limit**: give up before the battery does |
| 🔒 | **Lock the Mac** |
| 🖥️ | **Display off** |
| 🔓 | **Stop on unlock**: you're back, so it stops |
| 🌜 | **Sleep when done**: lights out when the timer ends |
| ▶️ | Release the cat |

The panel uses native macOS Liquid Glass. Aurora Glass picks its accents from a small local thumbnail of the display’s wallpaper each time you open the panel. Neutral or unavailable images use the original mint and violet. Stop stays coral. A slash means **off**.

## 😺 Read the cat

<img src="docs/menubar.png" width="260" alt="Outlined cat and filled cat menu bar icons">

**Outline** = dozing, nothing is held. **Filled** = on duty, with the time left beside it.

Insomania requests a spot near the clock. Command-drag the cat to save your preferred spot. If space runs short, the timer can collapse into the cat’s tooltip for the rest of the session. If macOS hides the cat entirely, reopen Insomania from Spotlight or Finder.

## 🛠️ Get your own cat

You need an Apple silicon Mac, macOS 26 or later, and the Command Line Tools (`xcode-select --install`). No Xcode.

```bash
git clone https://github.com/Athyuth/insomania.git
cd insomania
./scripts/build.sh
ditto .build/Insomania.app /Applications/Insomania.app
open /Applications/Insomania.app
```

Version 1.2.1 records a unique build ID, build number and source fingerprint in the app’s Info.plist. The build cache retains three signed generations. After verifying the signature, the build switches `.build/current` to the new generation. This links `.build/Insomania.app` to a signed bundle in your Mac’s temporary folder to avoid sync metadata. The `ditto` command above installs an independent copy that survives temporary file cleanup.

## 🔍 Under the fur

- Prevents idle system sleep with the IOKit assertion used by `caffeinate -i`. If the app quits or crashes, macOS releases the request.
- Turns the display off with `pmset displaysleepnow`.
- No admin password, no `sudo`, no network, no tracking.

```bash
./scripts/test.sh          # session logic, with a pretend lock and display
./scripts/test-ui.sh       # panel accessibility and menu bar behavior
./scripts/test-build.sh    # verify concurrent builds and failed publication
./scripts/screenshots.sh   # capture the app’s preview window and redraw the icons
```

## ⚠️ Cat warnings

If automatic locking fails, choose **Retry with manual lock** and press Control-Command-Q within 30 seconds. Insomania waits for lock confirmation before turning off the display. Stop can cancel pending actions until macOS accepts a power command.

- **Keep the lid open.** Closing it puts the Mac to sleep, cat or no cat.
- **Plug in the charger** for long nights. With a battery limit enabled, Insomania checks the internal battery before starting. During a session it keeps the Mac awake through a brief reading failure and retries for up to three seconds. A confirmed low battery stops the session immediately. External UPS levels are ignored.
- If the Mac sleeps during the countdown or lock check, Insomania cancels the pending start. Running sessions keep their original deadline. Insomania skips automatic sleep if the timer expires during sleep or within five seconds of waking.
- A lock failure takes priority over older warnings. While the screen is locked, warnings wait in the panel until you return.
- If macOS won’t release the keep-awake request, the panel shows **Stopping…** and retries at increasing intervals. A pending sleep request expires after five seconds, so a delayed recovery won’t unexpectedly put the Mac to sleep.
- After a confirmed lock, a missing lock reading alone won’t end your job. With **Stop on unlock** enabled, Insomania skips automatic sleep if it can’t confirm that the screen is still locked at the deadline.
- Locking and unlock detection use **undocumented macOS features**, so a future update could break them.
- The app is signed only for the Mac that builds it.

## 📜 License

[MIT](LICENSE). Adopt the cat, teach it tricks, share it.
