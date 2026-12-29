# Internet Notifier

A small macOS menu bar app that notifies you when your internet goes down, and again when it comes back.

- **Internet is down**: also tells you whether the Mac is off the network, or connected to a network that has no internet.
- **Internet is back**: tells you how long it was down.

It is written in Swift and has no third-party dependencies.

## Requirements

- macOS 13 or later
- Apple's Command Line Tools with Swift 5.9 or later (the full Xcode app is not needed):

```bash
xcode-select --install
```

## Install

There is no prebuilt download, so you build the app yourself:

```bash
git clone https://github.com/iammisterrahul/internet-notifier.git
cd internet-notifier
./build.sh
mkdir -p ~/Applications
cp -R "build/Internet Notifier.app" ~/Applications/
open ~/Applications/"Internet Notifier.app"
```

When macOS asks, click **Allow** so the app can send notifications.

## Usage

The app lives in the menu bar and has no Dock icon. Its icon shows the current state:

- Globe: the internet is up
- Globe with a slash: the internet is down
- Pause: alerts are off
- Three dots: checking

Click the icon to open the panel:

| In the panel | What it does |
|---|---|
| Status | Shows whether you're online, or since when you've been offline |
| Internet alerts | Turns alerts on or off |
| Open at login | Starts the app when you log in (off by default) |
| View stats | Opens the stats page in your browser |
| Send test alert | Checks that notifications reach you |
| Quit | Stops the app |

While alerts are off, the app makes no network checks and sends no internet alerts. It remembers your choice the next time it starts.

The panel also opens as a window the first time you run the app, and whenever you open the app again from Finder or Spotlight while it is running.

## Stats page

Choose **View stats** in the panel. The page opens in your browser and updates itself while the app is running. It shows:

- **Status**: whether you're online now, how you're connected, and the current response time
- **Speed**: download, upload and ping. Press **Run speed test** to measure them. Each test uses up to about 40 MB of data, and tests never run on their own.
- **Interruptions**: uptime, total downtime, a timeline, and a list of every outage with its length and likely cause

You can switch between the last 24 hours, 7 days and 30 days. Uptime counts only the time the app was checking, so time spent asleep or switched off is left out.

The page is served from your own Mac at `127.0.0.1`, and other devices can't open it.

## How it works

The app makes a small HTTPS request to Apple (`captive.apple.com`). If that is slow or fails, it also asks Google (`www.gstatic.com`). If either answers, you are online. To save battery, it checks less often when your Mac isn't plugged in:

| Power | Time between checks |
|---|---|
| Plugged in | 10 seconds |
| On battery | 20 seconds |
| Low Power Mode | 30 seconds |

- It also checks right away when macOS reports a network change, such as Wi-Fi dropping.
- It alerts after two failed checks in a row, so short blips are ignored. An alert usually arrives within 20 seconds when plugged in, or about 45 seconds in Low Power Mode.
- While the internet is down, it checks every 5 seconds for two minutes, then every 15 seconds.
- With no network at all, it waits for macOS to report one instead of retrying.
- After the Mac wakes from sleep, it waits 10 seconds for Wi-Fi to reconnect.

Besides those checks, the app uses the network only when you run a speed test, which uses Cloudflare's public server (`speed.cloudflare.com`). The app has no analytics.

History stays on your Mac, in `~/Library/Application Support/Internet Notifier/history.json`. Anything older than 90 days is deleted.

## Troubleshooting

**No notifications appear.** Open System Settings > Notifications > Internet Notifier and turn on Allow Notifications. Also check that a Focus mode isn't silencing them.

**You want to try it without disconnecting.** Quit the app, then run a local server for it to watch:

```bash
python3 -m http.server 8000 --bind 127.0.0.1
```

In another terminal:

```bash
open ~/Applications/"Internet Notifier.app" --args -probeURL http://127.0.0.1:8000
```

Stop the server to simulate an outage, and start it again to simulate recovery. Quit and reopen the app afterwards to return to normal checks. Simulated outages are saved in a separate `history-test.json`, so they don't affect your stats.

## Development

`./build.sh` runs the tests and then builds `build/Internet Notifier.app`.

- `Sources/ConnectionTracker.swift`: decides when to report down or up
- `Sources/AppDelegate.swift`: network checks, notifications, menu bar icon and window
- `Sources/PanelView.swift`: design of the panel
- `Sources/Icons.swift`: the slashed globe
- `Sources/History.swift`: records outages, response times and speed tests
- `Sources/SpeedTest.swift`: measures speed
- `Sources/StatsServer.swift`: serves the stats page to this Mac
- `Resources/stats.html`: the stats page
- `Sources/CheckSchedule.swift`: decides how often to check
- `Sources/main.swift`: starts the app
- `Tests/main.swift`: tests for the tracker, history and schedule

## Uninstall

Turn off **Open at login** if you enabled it, quit the app, and delete it from `~/Applications`. To remove your history too, delete the `~/Library/Application Support/Internet Notifier` folder.

## License

[MIT](LICENSE)
