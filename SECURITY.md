# Security

Report a security issue privately through **Security > Advisories > Report a vulnerability** on GitHub if available. Otherwise, ask a maintainer for a private reporting channel without describing the issue in public. Include the affected revision, platform, and reproduction steps using a disposable ship.

## Protect ship credentials

- Use the final HTTPS origin of a ship you control. The app also accepts HTTP for local development. HTTP exposes the access code and session cookie on the network.
- Never attach a `+code`, `urbauth` cookie, pier, `.aero-ship.env`, or raw test result bundle to a report. Logs, screenshots, and HTTP responses can contain private ship data. Reproduce with [the local example](Examples/Tally/README.md) when possible.
- Don't run code from a pull request with live ship settings. Some opt-in Groups tests post, react, and mark conversations read.

## Review native code as part of the app

`aero.json` selects code already in the binary. It doesn't grant permissions or prove who wrote a desk. Any served app can request a registered module ID. Verify the agent and data format before acting on a manifest.

`ModuleScope` limits the lifetime of a screen's subscriptions. It isn't a sandbox. A native screen can send authenticated requests and pokes as the signed-in ship. Review what each screen reads, writes, and sends off the device. Keep non-idempotent writes tied to an explicit user action and don't replay them after an uncertain response.
