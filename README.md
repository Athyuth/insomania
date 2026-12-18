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

<img src="docs/panel.png" width="640" alt="The Insomania panel when ready, and while a session is running">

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

Amber means **on**. Dim with a line through it means **off**.

## 😺 Read the cat

<img src="docs/menubar.png" width="260" alt="Outlined cat and filled cat menu bar icons">

**Outline** = dozing, nothing is held. **Filled** = on duty, with the time left beside it.

## 🛠️ Get your own cat

You need an Apple silicon Mac, macOS 26 or later, and the Command Line Tools (`xcode-select --install`). No Xcode.

```bash
git clone https://github.com/Athyuth/insomania.git
cd insomania
./scripts/build.sh
ditto .build/Insomania.app /Applications/Insomania.app
open /Applications/Insomania.app
```

The build links `.build/Insomania.app` to a signed bundle in your Mac’s temporary folder to avoid sync metadata. The `ditto` command above installs an independent copy that survives temporary file cleanup.

## 🔍 Under the fur

- Prevents idle system sleep with the IOKit assertion used by `caffeinate -i`. If the app quits or crashes, macOS drops them.
- Turns the display off with `pmset displaysleepnow`.
- No admin password, no `sudo`, no network, no tracking.

```bash
./scripts/test.sh          # session logic, with a pretend lock and display
./scripts/test-build.sh    # verify a signed rebuild in a temporary folder
./scripts/screenshots.sh   # redraw the pictures above
```

## ⚠️ Cat warnings

- **Keep the lid open.** Closing it puts the Mac to sleep, cat or no cat.
- **Plug in the charger** for long nights. With a battery limit enabled, Insomania stops if it can no longer read the internal battery. External UPS levels are ignored.
- If the Mac sleeps during the countdown or lock check, Insomania cancels the pending start. Running sessions keep their original deadline. Insomania skips automatic sleep if the timer expires during sleep or within five seconds of waking.
- Locking and unlock detection use **undocumented macOS features**, so a future update could break them.
- The app is signed only for the Mac that builds it.

## 📜 License

[MIT](LICENSE). Adopt the cat, teach it tricks, share it.
