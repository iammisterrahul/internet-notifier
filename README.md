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

The app has no Dock icon or window. Look for the Wi-Fi icon in the menu bar; it gets a slash through it while the internet is down.

Click the icon for:

| Menu item | What it does |
|---|---|
| Status line | Shows whether the internet is up, or since when it has been down |
| Send Test Notification | Checks that notifications reach you |
| Open at Login | Starts the app when you log in (off by default) |
| Quit Internet Notifier | Stops the app |

## How it works

- Every 10 seconds the app makes an HTTPS request to Apple (`captive.apple.com`) and Google (`www.gstatic.com`). If either answers, you are online.
- It also checks right away when macOS reports a network change.
- It alerts after two failed checks in a row, so short blips are ignored. An alert usually arrives within 10 to 20 seconds.
- While the internet is down, it checks every 5 seconds.
- After the Mac wakes from sleep, it waits 10 seconds for Wi-Fi to reconnect.

Those requests are the only network traffic. The app has no analytics and stores no history.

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

Stop the server to simulate an outage, and start it again to simulate recovery. Quit and reopen the app afterwards to return to normal checks.

## Development

`./build.sh` runs the tests and then builds `build/Internet Notifier.app`.

- `Sources/ConnectionTracker.swift`: decides when to report down or up
- `Sources/main.swift`: network checks, notifications and menu
- `Tests/main.swift`: tests for the tracker

## Uninstall

Turn off **Open at Login** if you enabled it, quit the app, and delete it from `~/Applications`.

## License

[MIT](LICENSE)
