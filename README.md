# Statsly

**A clearer view of how your Mac is doing.** Statsly is a native macOS system monitor for Apple Silicon MacBooks: a live 3D cutaway of your MacBook with its real fans and airflow, gauges, temperatures, battery, storage, network, desktop widgets, and plain-language answers to "why is my Mac slow, hot, loud or draining?"

Statsly only reads and explains. It never changes settings, never controls fans and never quits an app unless you click Force Quit.

[**⬇ Download the latest version (.dmg)**](../../releases/latest)

![Overview with the 3D MacBook](docs/screenshots/overview-3d-max.png)

*Screenshots are rendered from sample data.*

## Install

1. Download **Statsly-x.y.dmg** from the [latest release](../../releases/latest). That's the only file you need. You don't need to download `appcast.xml`: Statsly reads it by itself to check for updates.
2. Open it and drag **Statsly** into **Applications**.
3. Open Statsly from Applications.

### First launch: "Statsly Not Opened"

Statsly isn't notarized by Apple yet, so the first time you open it macOS stops it. You only need to do this once:

1. When you see **"Statsly" Not Opened**, click **Done**. Don't click Move to Trash.

   <img src="docs/screenshots/first-launch-not-opened.png" alt="Statsly Not Opened dialog with Move to Trash and Done buttons" width="300">

2. Open **System Settings › Privacy & Security** and scroll down to **Security**. Next to **"Statsly" was blocked to protect your Mac**, click **Open Anyway**.

   <img src="docs/screenshots/first-launch-open-anyway.png" alt="Privacy & Security showing Statsly was blocked, with an Open Anyway button" width="520">

3. Enter your password or use Touch ID, then click **Open Anyway** once more in the window that appears.

Statsly opens, and from then on it opens normally.

**Updates are built in.** Statsly checks GitHub for new versions (it asks first) and installs them with one click. Usually only the changed parts are downloaded. You can also choose **Statsly › Check for Updates…** at any time. Every update is signed, and Statsly refuses anything that isn't.

Requires macOS 15.6 or later on an Apple Silicon Mac.

## Features

- **3D MacBook:** a top-down cutaway of your model. MacBook Pro M4 Pro/Max shows two fans, the base MacBook Pro one, MacBook Air none. Fans spin at their real speed, and the airflow turns blue, yellow or red with the temperature. Click any part for details.
- **One-Click Diagnose:** a full health check in about 10 seconds: performance, storage (including drive S.M.A.R.T. status), battery, thermals, system and files. You get a score out of 100 with the scoring rules shown, each problem explained with what to do, and a history to compare against. It only reads; nothing is changed.
- **Ask a question:** pick "slow", "hot", "loud" or "draining" and get an answer from live readings.
- **Performance:** CPU per core (performance and efficiency), GPU, memory pressure and swap, with history.
- **Temperatures:** the important sensors first, every sensor on request, and the fans.
- **Battery:** health, cycles, real charging watts, time to full or empty, and which apps use the energy.
- **Battery forecast:** when health is likely to reach 80% and the battery 1,000 cycles at your pace, plus your charging habits over the last 7 days (hours at 100%, charging while hot) with tips.
- **Weekly report:** Monday to Sunday at a glance: the hottest day, the app behind the heat, the biggest battery drain, cycles used and storage growth, with a day-by-day list. Days Statsly wasn't running are marked as "nothing recorded". Optional Monday notification.
- **Storage:** a live breakdown of what fills your disk, and external drives.
- **App Impact:** which apps used the most energy, CPU, memory and wake-ups today, yesterday or over the last 7 days, and what used the battery while you were unplugged.
- **Reliability:** frozen apps flagged as soon as they stop responding (Wait or Force Quit, your call), how long your Mac takes to start up, and crashes from the last 30 days explained in plain words.
- **Hardware Test:** check the keyboard key by key, the trackpad (click, tap, right-click, force click, swipes), mouse, Touch ID, camera, microphone, speakers, display, ambient light and lid angle sensors, and Location Services. Includes a just-for-fun trackpad scale. Keyboard and trackpad tests can block input to the rest of the Mac while you test; esc gets you out.
- **Junk Finder:** finds screenshots, large, old and duplicate files (confirmed by SHA-256), PDFs and documents you haven't opened in months, and leftover installers. Search, filter by format or folder, sort, and preview each file with its size, location and dates. "Last opened" comes from Spotlight and says "Not recorded" when unknown. You choose the folders, and nothing is removed unless you move it to the Trash yourself. If you turned down access to a folder, Ask Again brings the macOS prompt back.
- **Network:** live speeds and usage history.
- **Sessions:** record a game, render or export, then replay how your Mac handled it.
- **Menu bar, your way:** up to 8 items (CPU, GPU, memory, CPU/GPU temperature, fans, network, disk, battery, power), each as a value, icon + value, label over value, bar, graph or ring, optionally colour-coded. Reorder by dragging, or combine them into one item. A click opens the item's own dropdown (2-minute graph, details, top apps) or the 3D MacBook / gauges popover, your choice per item. Changes apply instantly, and you pick how often it updates (1, 2 or 5 s) to save battery. Presets included (Settings › Menu Bar).
- **Update banner:** when a new version is out, a banner appears in the dashboard and menu bar popovers. Click it to read what's new and install; updates are signed and only install when you say so.
- **Control Center** (macOS 26): live controls for temperature and fan, CPU, memory, battery, network and free space, plus Record session and Weekly report. Control Center › Edit Controls › Statsly.
- **Share card:** turn your 3D Mac and its stats (and this week's highlights) into an image to post. Never includes your serial number or network details.
- **Desktop widgets:** 16 designs in small, medium and large. Right-click the desktop › Edit Widgets… › search "Statsly".
- **Themes:** Statsly, Ocean, Forest, Sunset, Mountain, Rain and Sunny.
- **Playground:** try Statsly as a different MacBook (M4, M4 Pro, M4 Max, Air) and drive every reading by hand. Battery, storage and widgets keep showing your real Mac.

| Menu bar | Widgets |
|---|---|
| ![Menu bar popover](docs/screenshots/popover-3d.png) | ![Widgets](docs/screenshots/widgets.png) |

| Menu bar editor | CPU dropdown |
|---|---|
| ![Menu bar settings](docs/screenshots/settings-menubar.png) | ![CPU dropdown](docs/screenshots/menubar-dropdown-cpu.png) |

| Weekly report | Share card |
|---|---|
| ![Weekly report](docs/screenshots/weekly-report.png) | ![Share card](docs/screenshots/share-card.png) |

| One-Click Diagnose | Junk Finder |
|---|---|
| ![One-Click Diagnose](docs/screenshots/health-check.png) | ![Junk Finder](docs/screenshots/junk-finder.png) |

| App Impact | Reliability |
|---|---|
| ![App Impact](docs/screenshots/app-impact.png) | ![Reliability](docs/screenshots/reliability.png) |

| Ask a question | Storage |
|---|---|
| ![Diagnose](docs/screenshots/diagnose-hot.png) | ![Storage](docs/screenshots/storage.png) |

![Hardware Test](docs/screenshots/hardware-test.png)

![Sunset theme](docs/screenshots/theme-sunset.png)

## Privacy

- Everything stays on your Mac. Statsly has no account, no analytics and no tracking.
- It connects to the internet for only two things: checking GitHub for updates, and the public IP lookup, which is off until you turn it on.
- The serial number and IP addresses are hidden until you reveal them, and never exported.
- Widgets only receive data with private details removed.
- Hardware Test asks for camera, microphone, Touch ID, Location or Accessibility only when you start that test. Nothing is recorded, and the location is shown on screen only. The location check uses macOS Location Services, which finds your Mac from nearby Wi-Fi.

## How it reads your Mac

| Data | Source |
|---|---|
| CPU and memory load, battery, storage, network, processes | Public macOS APIs |
| GPU load | IORegistry (`AGXAccelerator`) |
| Temperatures, fans, system power | SMC, read-only |
| CPU and GPU clocks, GPU power | IOReport (private API) |

Private APIs can change in a macOS update. When one fails, Statsly hides that section instead of showing wrong numbers.

## License

MIT. See [LICENSE](LICENSE). © 2026 Shandy Putra Pratama.

Statsly is not related to the "Stats" menu bar app.
