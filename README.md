# ChemFoam

**See and control your Mac from any phone, tablet or computer — on any network — right in the web browser.**

ChemFoam streams your Mac's screen in real time (hardware H.264, ~15 ms on the same Wi-Fi) and lets you click, type, scroll and drag on it remotely. Nothing needs to be installed on the device you connect *from*: just open a link in Chrome, Safari, Edge or Firefox.

| | |
|---|---|
| 🖥️ **Host** | Your Mac (the computer being controlled) |
| 📱 **Viewer** | Any device with a modern browser — iPhone, Android, iPad, Windows, Linux, another Mac |
| 🌍 **Networks** | Same Wi-Fi, or anywhere on the internet (mobile data, another Wi-Fi, another city) |
| 🔐 **Security** | Every link includes a private access key — without it, connections are refused |

---

## Table of contents

1. [What you need](#1-what-you-need)
2. [Install the tools (one time)](#2-install-the-tools-one-time)
3. [Download ChemFoam](#3-download-chemfoam)
4. [Start ChemFoam for the first time](#4-start-chemfoam-for-the-first-time)
5. [Give macOS permissions (one time)](#5-give-macos-permissions-one-time)
6. [Connect from another device](#6-connect-from-another-device)
7. [Using it: touch, mouse & keyboard](#7-using-it-touch-mouse--keyboard)
8. [Everyday commands](#8-everyday-commands)
9. [Optional: keyboard shortcuts (⌃⌥⌘R / S / L)](#9-optional-keyboard-shortcuts-r--s--l)
10. [Security — please read](#10-security--please-read)
11. [Troubleshooting](#11-troubleshooting)
12. [Advanced options](#12-advanced-options)
13. [How it works](#13-how-it-works)
14. [Uninstall](#14-uninstall)

---

## 1. What you need

**On the Mac you want to control (the host):**

- macOS **13 Ventura or newer** (Apple Silicon or Intel)
- An administrator account (to install tools and grant permissions)
- About 1 GB of free disk space (developer tools + build)

**On the device you connect from (the viewer):**

- Any recent browser: **Chrome, Edge, Safari (iOS 16.4+ / macOS), or Firefox**
- Nothing to install

---

## 2. Install the tools (one time)

Open the **Terminal** app on the Mac (press `⌘ Space`, type **Terminal**, press Enter), then run these commands one by one.

**a) Apple's developer tools** (provides the Swift compiler and `git`):

```bash
xcode-select --install
```

A window pops up — click **Install** and wait until it finishes. If it says *"already installed"*, you're good.

**b) Homebrew** (a package manager for macOS) — skip if `brew --version` already works:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

When it finishes, follow the **"Next steps"** it prints (on Apple Silicon Macs that's usually two `echo … >> ~/.zprofile` / `eval …` lines), then close and reopen Terminal.

**c) Node.js and Cloudflare's tunnel tool:**

```bash
brew install node cloudflared
```

- `node` runs the ChemFoam server (version 18 or newer is required).
- `cloudflared` gives you a link that works **from any network**. It's optional — without it, ChemFoam works on the same Wi-Fi only.

**Check everything is installed:**

```bash
swift --version && node --version && cloudflared --version
```

All three should print a version number.

---

## 3. Download ChemFoam

```bash
cd ~/Downloads
git clone https://github.com/naresh-naik/chemfoam.git
cd chemfoam
```

> Every command below is run from inside this `chemfoam` folder. If you open a new Terminal window later, run `cd ~/Downloads/chemfoam` first.

---

## 4. Start ChemFoam for the first time

```bash
./start.sh
```

The first run takes 1–2 minutes because it:

1. installs the server's dependencies (`npm install`),
2. compiles the native Mac app (`swift build`),
3. creates your **private access key** (saved in `.chemfoam-token`),
4. creates a certificate for the secure Wi-Fi link (saved in `.chemfoam-tls/`),
5. starts the server, the Mac host and the internet tunnel.

When it's done you'll see something like:

```
=============================================================
  🚀 ChemFoam is now running in the background
=============================================================
📱 Same Wi-Fi:         http://192.168.1.20:3000/?k=3f9a…
⚡ Same Wi-Fi (lowest): https://192.168.1.20:3443/?k=3f9a…
💻 This Mac:          http://localhost:3000/?k=3f9a…
🌍 Any network:       https://random-words.trycloudflare.com/?k=3f9a…
🔐 Keep these links private — anyone with one can control this Mac.
```

Later starts take only a few seconds. You can close the Terminal window — ChemFoam keeps running in the background.

---

## 5. Give macOS permissions (one time)

macOS protects screen recording and input control. The **first time** ChemFoam starts, macOS asks for permission. Grant both to the app you started ChemFoam from — normally **Terminal**:

1. Open **System Settings → Privacy & Security**.
2. **Screen & System Audio Recording** → turn **Terminal** **on**.
   *(lets ChemFoam see your screen)*
3. **Accessibility** → turn **Terminal** **on**.
   *(lets ChemFoam click and type for you — on some macOS versions this page is called **Device Control and Data Access**)*
4. If macOS asks to **"Quit & Reopen"** Terminal, allow it.
5. Restart ChemFoam so it picks up the new permissions:

```bash
./stop.sh && ./start.sh
```

> If you start ChemFoam from another app (e.g. VS Code's terminal, iTerm), give the permissions to **that** app instead.
>
> ChemFoam does **not** need *Full Disk Access* — leave it off.

---

## 6. Connect from another device

Copy one of the links from `./start.sh` (or run `./status.sh` any time to see them again) and open it in a browser on the other device. **Always copy the whole link, including the `?k=…` part** — that's the access key.

| Where is the other device? | Use this link | Notes |
|---|---|---|
| **Same Wi-Fi** | 📱 `http://<mac-ip>:3000/?k=…` | Works immediately, no warnings. Hardware video over WebRTC. |
| **Same Wi-Fi, lowest delay** | ⚡ `https://<mac-ip>:3443/?k=…` | ~15 ms delay. The first time, the browser warns *"connection is not private"* — that's because the certificate was made by your own Mac. Tap **Advanced / Show Details → Proceed / Visit this website** (once per device). |
| **Any other network** (mobile data, a friend's Wi-Fi, anywhere) | 🌍 `https://….trycloudflare.com/?k=…` | Needs `cloudflared` (step 2c). ⏳ A **new** link takes **1–2 minutes** to start working worldwide — if you see *Error 1033* or *"can't be reached"*, wait a minute and reload. |
| **The Mac itself** (testing) | 💻 `http://localhost:3000/?k=…` | Shows your screen inside itself (a "hall of mirrors" — that's normal). |

**Tips**

- 📲 On a phone, use **Share → Add to Home Screen** for a full-screen, app-like experience.
- 🔁 The 🌍 link **changes every time ChemFoam restarts**. Run `./status.sh` (or press ⌃⌥⌘L, see section 9) to get the current one.
- 😴 Keep the Mac **awake** while you're away (see [Troubleshooting](#11-troubleshooting)).

---

## 7. Using it: touch, mouse & keyboard

| Action | On a phone / tablet | On a computer |
|---|---|---|
| Move the pointer | Touch and move | Move the mouse |
| Click | Tap | Click |
| Double-click | Double-tap | Double-click |
| Right-click | — | Right-click |
| Drag / select text | Touch, hold and move | Click and drag |
| Scroll | Two-finger swipe | Mouse wheel / trackpad |
| Type | Tap the screen — the keyboard appears | Just type (shortcuts like ⌘C / ⌘V work) |

**See live performance:** add `&stats=1` to the end of any link. A small overlay shows the connection type, delay, frames per second and bitrate.

> 🟣 While someone is connected, macOS shows a **purple screen-recording icon** in the menu bar. That's a macOS privacy feature and can't be hidden. ChemFoam only records while a viewer is connected, so the icon disappears ~5 seconds after everyone leaves.

---

## 8. Everyday commands

Run these from the `chemfoam` folder:

| What you want | Command |
|---|---|
| Start ChemFoam (runs in the background) | `./start.sh` |
| Stop ChemFoam | `./stop.sh` |
| Is it running? Show my links | `./status.sh` |
| Run in the foreground (stop with `Ctrl+C`) | `./run.sh` |

The `npm start`, `npm stop` and `npm run status` aliases also work.

---

## 9. Optional: keyboard shortcuts (⌃⌥⌘R / S / L)

Control ChemFoam from anywhere on your Mac, without opening Terminal.

**Install (one time):**

```bash
./install-shortcuts.sh
```

This installs a small background app, **ChemFoam** (in `~/Applications`), which starts automatically when you log in.

| Shortcut | What it does |
|---|---|
| **⌃⌥⌘R** — Control + Option + Command + **R** | **Start** ChemFoam. When the link is live it's **copied to your clipboard** and a notification appears. If ChemFoam is already running, it just copies the current link (the link doesn't change). |
| **⌃⌥⌘S** — Control + Option + Command + **S** | **Stop** ChemFoam |
| **⌃⌥⌘L** — Control + Option + Command + **L** | **Copy** the current link to the clipboard |

**Permissions for the shortcuts (one time):** when ChemFoam is started by a shortcut, macOS checks permissions against the **ChemFoam** app, not Terminal. So:

1. Press **⌃⌥⌘R**. macOS asks for Screen Recording permission → click **Open System Settings**.
2. Turn **ChemFoam** on in **Screen & System Audio Recording**.
3. Turn **ChemFoam** on in **Accessibility** (*Device Control and Data Access*).
   If it's not in a list, click **+**, press `⌘⇧G`, type `~/Applications`, and choose **ChemFoam**.
4. Press **⌃⌥⌘S**, then **⌃⌥⌘R**. You should get *"ChemFoam is ready 🌍 — link copied"*.

> ⚠️ **Re-running `./install-shortcuts.sh` makes macOS treat ChemFoam as a new app**, and your old approval silently stops working (you'd see the permission prompt again even though the switch is on). Fix: in each permission list select **ChemFoam**, click **–** to remove it, then add it again with **+** — or run:
> ```bash
> tccutil reset ScreenCapture com.chemfoam.app; tccutil reset Accessibility com.chemfoam.app
> ```
> and approve it again.

To remove the shortcuts: `./uninstall-shortcuts.sh`

---

## 10. Security — please read

- 🔑 **The access key is the only thing protecting your Mac.** Anyone with a full link can see and control your screen. Share links only with people you trust, through private channels.
- ♻️ **Change the key** at any time (all old links stop working immediately):
  ```bash
  rm .chemfoam-token && ./start.sh
  ```
- 🗂️ `.chemfoam-token` and `.chemfoam-tls/` are private and are excluded from git by `.gitignore`. **Never commit or share them.**
- 🛑 **Stop ChemFoam when you don't need it** (`./stop.sh` or ⌃⌥⌘S). When it's stopped, nothing is reachable.
- 🌐 The 🌍 link goes through Cloudflare's free "quick tunnel" (TLS-encrypted). Video is sent peer-to-peer whenever possible; public STUN servers are used only to discover your network address — no video passes through them.

---

## 11. Troubleshooting

| Problem | Fix |
|---|---|
| **`./start.sh` says "Failed to build the macOS host"** | It now prints the compiler's error and the full log path (`/tmp/chemfoam-build.log`). The most common cause is outdated or mismatched **Command Line Tools** after a macOS update: open *System Settings → General → Software Update* and install any **Command Line Tools** update, or reinstall them with `sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install`. Then run `./start.sh` again. |
| **"Access key required"** | The `?k=…` part is missing from the link. Copy the full link again from `./status.sh`. |
| **Cloudflare "Error 1033"** or **"site can't be reached"** | The link is either **brand new** (wait 1–2 minutes and reload) or **old** — ChemFoam was restarted and the 🌍 link changed. Get the current one with `./status.sh` or ⌃⌥⌘L. |
| **"The Mac is offline"** | ChemFoam isn't running on the Mac. Run `./start.sh`. |
| **Black screen** | Screen Recording permission is missing (section 5, or section 9 if you use the shortcuts). Then `./stop.sh && ./start.sh`. |
| **I can see but can't click or type** | Accessibility permission is missing (section 5 / 9). Then `./stop.sh && ./start.sh`. |
| **Permission prompt keeps coming back even though the switch is on** | macOS kept an approval for an older build. Remove the entry with **–** and add it again with **+** (or use the `tccutil reset` command in section 9), then restart ChemFoam. |
| **No 🌍 link is shown** | `cloudflared` isn't installed (`brew install cloudflared`), or the tunnel is still starting — wait a few seconds and run `./status.sh`. |
| **Laggy or blurry** | Add `&stats=1` to the link to see the connection. On the same Wi-Fi, use the ⚡ `https://…:3443` link. ChemFoam lowers quality automatically on slow networks. |
| **Connection drops when I leave the Mac** | The Mac went to sleep. Keep it awake with `caffeinate -dis &` in Terminal (stop with `killall caffeinate`), or in *System Settings → Battery/Energy* prevent sleep while plugged in. |
| **Something else** | Look at the logs: `/tmp/chemfoam-server.log`, `/tmp/chemfoam-host.log`, `/tmp/chemfoam-tunnel.log`, `/tmp/chemfoam-hotkeys.log`. |

---

## 12. Advanced options

**Link options** — add to the end of any link:

| Option | Effect |
|---|---|
| `&stats=1` | Show the live performance overlay |
| `&transport=webrtc` | Force peer-to-peer UDP (WebRTC) |
| `&transport=ws` | Force WebSocket streaming |
| `&simulate=remote` | Test on the same Wi-Fi as if you were on a different network |

**Environment variables** — e.g. `PORT=4000 ./start.sh`:

| Variable | Default | Meaning |
|---|---|---|
| `PORT` | `3000` | Main HTTP port |
| `HTTPS_PORT` | `3443` | Secure Wi-Fi link port |
| `CHEMFOAM_TUNNEL` | `1` | Set to `0` to disable the internet (Cloudflare) link |
| `CHEMFOAM_STUN` | Google + Cloudflare | Comma-separated STUN servers for peer-to-peer; empty to disable |

---

## 13. How it works

```
Mac screen ─► ScreenCaptureKit ─► H.264 hardware encoder ─► Node.js server ─┬─► WebSocket ─► browser (WebCodecs)
                                                                          └─► WebRTC / UDP ─► browser (<video>)
Mac mouse & keyboard ◄── CGEvent ◄── input messages ◄────────────────────────── viewer's taps, clicks & keys
```

1. **Capture** — Apple's ScreenCaptureKit captures the main display at up to 60 FPS, **only while a viewer is connected**.
2. **Encode** — the Mac's hardware H.264 encoder (VideoToolbox, low-latency mode) compresses each frame immediately — no buffering or frame reordering.
3. **Deliver** — the viewer automatically picks the best path:
   - **Same Wi-Fi with a secure page:** WebSocket + WebCodecs hardware decoding (lowest delay, ~15 ms).
   - **Internet or plain-`http` pages:** **WebRTC over UDP, peer-to-peer** — lost packets are resent individually instead of freezing the stream.
   - **Strict firewalls:** if no UDP path works within 8 s, it falls back to WebSocket through the tunnel.
4. **Adapt** — on a slow network the server skips stale frames, jumps to a fresh keyframe and lowers the bitrate (1–10 Mbps), then raises it again when the network recovers.
5. **Cursor** — the cursor is drawn by the viewer instantly instead of waiting for video, and the Mac streams its real cursor position 120 times per second.
6. **Input** — taps, clicks, drags, scrolls and keystrokes are injected into macOS with CoreGraphics (`CGEvent`).

**Project layout**

```
chemfoam/
├── start.sh / stop.sh / status.sh / run.sh   ← everyday commands
├── common.sh                                  ← shared settings (key, certificate, tunnel)
├── install-shortcuts.sh / uninstall-shortcuts.sh
├── launch-detached.sh                         ← starts ChemFoam fully detached from a terminal
├── server/src/
│   ├── server.js                              ← relay server + the browser viewer page
│   └── webrtc.js                              ← WebRTC (UDP) transport
└── macos-host/
    ├── Sources/                               ← native Mac host (capture, H.264, input)
    └── HotkeyApp/                             ← keyboard-shortcut helper app
```

---

## 14. Uninstall

```bash
./stop.sh
./uninstall-shortcuts.sh          # only if you installed the shortcuts
cd .. && rm -rf chemfoam
```

Optionally, remove **Terminal** / **ChemFoam** from *System Settings → Privacy & Security → Screen & System Audio Recording* and *Accessibility*, and uninstall the tools with `brew uninstall cloudflared node`.
