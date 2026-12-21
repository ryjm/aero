# Aero

Aero is an iPhone client for Urbit. Sign in to a ship, choose an installed app, and open it in SwiftUI or in its existing web interface. Both use the same Gall agent and the same data.

- **[Build a native module for Aero](docs/native-modules.md)** if you want Aero to handle sign-in, app discovery, navigation, and web fallback.
- **[Use AeroKit in your own iOS app](docs/aerokit.md)** if you want to ship a separate binary. The Swift package has no third-party dependencies.

<p>
  <img src="docs/images/apps.webp" width="31%" alt="Aero's dock on the local Tally ship">
  <img src="docs/images/groups.webp" width="31%" alt="Groups showing sample communities and unread counts">
  <img src="docs/images/forge.webp" width="31%" alt="Forge browsing a sample Urgit repository in dark mode">
</p>

## Run a working example

[Tally](Examples/Tally/README.md) is a counter you can change from an iPhone simulator and a browser. The example runs a real Gall agent on a disposable local `~zod`. You don't need an Urbit identity, a signing team, or a production ship.

On a Mac with Xcode 26.6 or later, an iPhone simulator, Python 3.9+, and `curl`:

```sh
git clone https://github.com/ryjm/aero.git
cd aero
open App/Aero.xcodeproj
python3 Examples/Tally/run.py --download
```

The script downloads and verifies [Vere 4.6](https://github.com/urbit/vere/releases/tag/vere-v4.6), boots the ship in a temporary directory, and prints its local URL and access code. Leave it running. If you already have Vere, replace `--download` with `--urbit /path/to/urbit`.

1. In Xcode, select **Aero** and an iPhone simulator. Press **Run** using the default Debug configuration.
2. Enter the script's **Ship URL** and **Access code**. Tap **Connect**, then the blue **T** in the dock. You can also tap the grid and choose **Tally**. Tap **Add 1**.
3. Open the printed browser URL on the Mac and sign in with the same code. The count is `1`. Click **Add 1**. The phone updates to `2` without a refresh.
4. On the phone, choose **More > Open on web**. The web form shows the same count. Press **Ctrl-C** in the terminal when you're done. The script stops the ship and deletes its data.

To try just the UI, open [TallyModule.swift](App/Aero/Tally/TallyModule.swift) in Xcode and resume the preview. To test the ship without Xcode, use Swift 6 on Linux and run `python3 Examples/Tally/run.py --download --check`.

## How a desk opens natively

A web app opts in by serving `aero.json` at its web root. For Tally, that's `/apps/tally/aero.json`:

```json
{"module":"tally","minVersion":"1.0.0"}
```

Aero matches the ID and minimum version against [screens compiled into the app](App/Aero/AeroApp.swift). A manifest can't install code. Tally is registered only in Debug builds. A missing or incompatible module normally opens the web app instead. [Groups has a built-in binding](docs/native-modules.md#5-verify-the-web-path).

Check a manifest without a ship or Xcode:

```sh
swift run aero-check tally 1.0.0 Examples/Tally/desk/aero.json
```

## Read the code

| Start here | What to look for |
| --- | --- |
| [Tally screen](App/Aero/Tally/TallyModule.swift) and [Gall agent](Examples/Tally/desk/app/tally.hoon) | A complete native module, including live updates and a web fallback. |
| [Forge](App/Aero/Forge/ForgeModule.swift) and [UrgitKit](Sources/UrgitKit) | A separate Swift client library for `%urgit`, plus a native repository browser. |
| [Seer](App/Aero/Seer/SeerScreen.swift) | Review sessions, forms, and handoff to the web app. |
| [Workbench](App/Aero/Workbench/WorkbenchModule.swift) | Related screens for Obelisk, Graph Viz, and Heathcliff. |
| [Groups](App/Aero/Groups/GroupsModule.swift) | Channels, threads, and direct messages. |
| [AeroKit](Sources/AeroKit) | Authentication, scries, pokes, subscriptions, HTTP requests, and module resolution. |

The app targets iOS 17 and later. The package also targets macOS 14 and later. For a real ship, use its HTTPS origin and the result of `+code` in the dojo. Aero stores the code in the iOS Keychain. Treat it like a password.

See [Contributing](CONTRIBUTING.md) for checks and pull requests, [Security](SECURITY.md) for reporting sensitive issues, and [design notes](docs/design) for historical decisions.

## License

[MIT](LICENSE). The [sigil geometry](App/Aero/Sigils/NOTICE.txt) carries Tlon's MIT notice.
