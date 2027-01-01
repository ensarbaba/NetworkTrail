# NetworkTrail

See every `URLSession` request of your iOS app on your Mac, from the Simulator or an iPhone. No proxy and no certificate. For the Simulator, you paste one short snippet.

![The NetworkTrail window: apps, requests, and one request with masked secrets](docs/images/networktrail.png)

- Headers, query parameters, and JSON or image bodies
- Filters for failed, slow, and duplicate requests
- Copy as cURL, or copy the full request and response
- Tokens and passwords are masked until you click **Show Secrets**
- An MCP server, so that Claude Code, Codex, or Cursor can read the requests

## Install

Download [NetworkTrail.dmg](https://github.com/ensarbaba/NetworkTrail/releases/latest/download/NetworkTrail.dmg) and drag NetworkTrail into **Applications**. It must stay there, because your app loads a framework from it.

You need macOS 15, Xcode 26.2, and an app for iOS 17 or later.

## Connect your app

### Simulator

Add this to the launch code of your app, for example `App.init`, and run a Debug build:

```swift
#if DEBUG && targetEnvironment(simulator)
Bundle(path: "/Applications/NetworkTrail.app/Contents/Resources/NetworkTrailSimulator.framework")?.load()
#endif
```

Your app shows in the sidebar. To try NetworkTrail without your own app, run the `DemoApp` scheme of this repository and tap **Run all**.

### iPhone

1. Add this repository as a Swift package, and add `NetworkTrailSDK` to your app target.
2. In NetworkTrail, click **Setup Snippet** and select **iPhone**. Copy the start code into the launch code of your app, and the two entries into its `Info.plist`.
3. Run a Debug build. Use the same Wi-Fi network as the Mac, or a cable.
4. Click **Allow** when the Mac and the iPhone ask for access to the local network.

If you clicked **Don't Allow**, change it on that device in **Privacy & Security > Local Network**.

CAUTION: The connection to an iPhone is not encrypted. A person on the same network can read the requests. Use a network that you trust, or a cable with Wi-Fi off.

## AI agents (MCP)

1. Turn on **Enable MCP Server** in **NetworkTrail > Settings…**.
2. For Claude Code or Codex, copy the command and run it in Terminal. For Cursor or another client, copy the JSON and add it to the MCP settings of the client.
3. Start a new session and ask, for example: "Which requests failed in my app, and why?"

Keep NetworkTrail open. The agent can list the apps and requests, and read one request with its response. It cannot change anything.

CAUTION: The agent can send what it reads to its AI provider. Secrets with a known name, such as `Authorization` or `password`, are always masked. Other data is not, for example names and email addresses. Requests to hosts that you hide are not shared.

## Limits

- Only `URLSession` traffic. `WKWebView` and raw sockets do not show.
- An iPhone app connects only to the Mac that built it, and the source files must still be there.
- NetworkTrail keeps the newest 10,000 requests and up to 500 MB of bodies. An agent gets the first 16 KB of a body, and no images.
- NetworkTrail uses port 43000, so only one copy can receive requests at a time.
- An app that already contains Pulse can stop with an error.
- Pulse also saves the traffic in the data container of your app, for up to 14 days.

## Build from source

Open `NetworkTrail.xcworkspace`, build the `NetworkTrailMac` scheme, and copy `NetworkTrail.app` from the build folder to `/Applications`.

## Bugs

Open a [bug report](https://github.com/ensarbaba/NetworkTrail/issues/new?template=bug_report.yml). For a crash, add the `.ips` file from `~/Library/Logs/DiagnosticReports`. The report is public, so remove tokens and private URLs first.

NetworkTrail sends no crash reports and no captured data to a server. It asks GitHub for a new version only if you permit it.

## More

[Roadmap](docs/roadmap.md) · [MIT License](LICENSE) · [Licenses of other code](NOTICE), including [Pulse](https://github.com/kean/Pulse), the MCP Swift SDK, and Sparkle
