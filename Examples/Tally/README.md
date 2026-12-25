# Run Tally on a fake ship

Tally stores one count in a [Gall agent](desk/app/tally.hoon). A [SwiftUI screen](../../App/Aero/Tally/TallyModule.swift) and a [web form](desk/app/tally/page.hoon) use the same count. The ship runs real Urbit code with a disposable identity, disconnected from the live network.

<p>
  <img src="../../docs/images/tally-native.webp" width="30%" alt="SwiftUI after one increment">
  <img src="../../docs/images/tally-web.webp" width="30%" alt="The same counter after a second increment in Aero's web view">
</p>

## Start the example

Run this from the checkout on macOS or Linux with Python 3.9+ and `curl`:

```sh
python3 Examples/Tally/run.py --download
```

The [launcher](run.py) downloads Vere 4.6 for Apple silicon or x86-64 Macs, or for ARM64 or x86-64 Linux. It checks the archive's SHA-256, boots a fresh `~zod` on loopback, and installs the desk. The first boot needs network access for the pill. To use a local binary instead, replace `--download` with `--urbit /path/to/urbit`.

1. Open the printed browser URL and sign in with the temporary code. Click **Add 1**. The count changes from `0` to `1`.
2. On the same Mac, run the **Aero** scheme in `App/Aero.xcodeproj` on an iPhone simulator. Use Debug. Enter the printed **Ship URL** and **Access code**, tap **Connect**, and open **Tally**. The count is `1`.
3. Click **Add 1** in the browser. The native count changes to `2` because the agent sends a fact on `/count`. Tap **Add 1** on the phone and reload the browser. Both show `3`.
4. In Aero, choose **More > Open on web** to open the same form without signing in again. After submitting the form, choose **More > Apps** to return to the dock. The back button follows the page's history.

Press **Ctrl-C** to stop the launcher and delete its temporary pier. Each run creates a new ship. Don't reuse the previous address and code. A physical iPhone's loopback is the phone itself, not the Mac.

Next, [adapt the module to your own desk](../../docs/native-modules.md). To change just the UI without a running ship, try the interactive Xcode preview at the bottom of `TallyModule.swift`.

## Check the integration

Each command below creates its own ship, checks the final count on that ship, then shuts it down.

```sh
python3 Examples/Tally/run.py --download --check
```

This checks the served manifest with `aero-check` at the required version and below it, then runs [both live Swift tests](../../Tests/AeroKitLiveTests) against the disposable ship. The client signs in, watches Docket and reads the desk list. A fresh scry and the first Tally watch fact must agree. Tally must reject an unsupported action without changing the count. A single increment must then change both the watch and a fresh read to `1`.

For [the iOS test](../../App/AeroUITests/TallyUITests.swift), use a dedicated simulator. The test signs in, changes the count natively and on the web, then reopens the native view at `2`. Run `xcrun simctl list devices available`, set `UDID` to that simulator's identifier, then run:

```sh
python3 Examples/Tally/run.py --download --ui-test "$UDID"
```

## Install by hand

Use this route to edit the Hoon and keep the pier between runs.

Download [Vere 4.6](https://github.com/urbit/vere/releases/tag/vere-v4.6) for your platform. Extract the executable into a new directory and rename it `urbit`. In that directory, run:

```sh
./urbit -F zod -b 127.0.0.1 --http-port 47282
```

Vere downloads the boot pill and creates a `zod` directory. Use this directory, not an existing ship. At the `~zod:dojo>` prompt, enter each line separately:

```hoon
|mount %base
|mount %landscape
|new-desk %tally, =gall %.y
|mount %tally
```

### Copy and install the desk

In a second terminal, run this from the Aero repository root. Replace the path with the `zod` directory Vere created.

```sh
sh Examples/Tally/copy-desk.sh /path/to/zod
```

The script copies the HTTP library from `%base`, the docket files from `%landscape`, and [Tally's source](desk/) into the mounted desk. Back in Dojo, run:

```hoon
|commit %tally
|install our %tally
+code
```

Open [Tally](http://127.0.0.1:47282/apps/tally) and sign in with the code. Select **Add 1**. The count changes from `0` to `1`. In the same browser, [read the count](http://127.0.0.1:47282/~/scry/tally/count.json) or [inspect the native manifest](http://127.0.0.1:47282/apps/tally/aero.json).

Use `http://127.0.0.1:47282` and the same code in the iOS Simulator. Reload the browser page to see changes made in Aero.

To stop the ship, enter `|exit` in Dojo. Once Vere exits, delete the disposable `zod` directory to discard the counter and login.
