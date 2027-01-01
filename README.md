# NetworkTrail

NetworkTrail is a Mac app. It shows the `URLSession` traffic of a Debug iOS app in the iOS Simulator or on an iPhone.

- NetworkTrail does not use a proxy or a custom certificate.
- For the Simulator, you do not add a Swift package to your app, and you do not change its `Info.plist`.
- For the Simulator, you paste one snippet into your app one time.

![The NetworkTrail window: the apps on the left, the table of requests in the middle, and the selected request with masked secrets on the right](docs/images/networktrail.png)

## What works now

- A live table of requests with start time, status, method, host, path, size, and duration. You can show or hide each column, except Status and Path.
- A line in the table shows where an app started again.
- An inspector for each request: URL, query parameters, headers, and bodies. JSON bodies have colors, and image bodies show as images.
- Copy URL, Copy as cURL, and Copy Request and Response
- Masks for secret values, for example tokens and passwords. Click **Show Secrets** to see the values.
- Filters for failed, slow, and duplicate requests. You can change the limits for slow and duplicate requests.
- A Hosts filter that hides the requests to the hosts that you select
- Search, Pause, and Clear for one app or for all apps
- One sidebar row for each app on each Simulator or iPhone. An app stays in the list after it disconnects.
- An MCP server, so that AI agents such as Claude Code, Codex, and Cursor can read the captured requests. It is off by default.
- An optional menu bar item. With the menu bar item, NetworkTrail can also start when you log in.
- Updates inside the app

## Requirements

- macOS 15 or later
- Xcode 26.2 or later
- iOS 17 or later, in the Simulator or on an iPhone

## Install

1. Download [NetworkTrail.dmg](https://github.com/ensarbaba/NetworkTrail/releases/latest/download/NetworkTrail.dmg) from the newest release.
2. Open the file, and drag NetworkTrail into the **Applications** folder. The snippet loads a framework from that location.
3. Start NetworkTrail from the **Applications** folder.

On the second start, NetworkTrail asks if it can check for updates. You can change this in **NetworkTrail > Settings…**. To check at any time, select **NetworkTrail > Check for Updates…**.

## Add NetworkTrail to your iOS app

1. In NetworkTrail, click **Setup Snippet** at the bottom of the window.
2. Click **Copy Snippet**.
3. Paste the snippet one time into the launch code of your app, for example `App.init`.
4. Run a Debug build of your app in the iOS Simulator.

The app shows in the NetworkTrail sidebar, and its requests show in the table. This is the snippet:

```swift
#if DEBUG && targetEnvironment(simulator)
Bundle(path: "/Applications/NetworkTrail.app/Contents/Resources/NetworkTrailSimulator.framework")?.load()
#endif
```

Release builds and builds for devices do not contain this code.

## Try it with DemoApp

The repository contains a sample iOS app, DemoApp. DemoApp contains the snippet.

1. Select the scheme **DemoApp** and an iOS Simulator.
2. Run DemoApp.
3. Tap **Run all**, or tap one call: GET, POST JSON, a 418, a duplicate, a slow call, a 404, a 500, a bad host, an image, or a call with secrets.

The requests show in NetworkTrail. Each row in DemoApp shows the last result of its call.

## How it works

The snippet loads `NetworkTrailSimulator.framework` into your app. The framework uses [Pulse](https://github.com/kean/Pulse) to record the `URLSession` traffic. Then it sends the records to the Mac app on `127.0.0.1:43000`.

Pulse also saves the traffic on disk, in the data container of your app: `Library/Logs/com.github.kean.logger`. By default, Pulse keeps up to 256 MB there and removes data after 14 days. NetworkTrail does not read this copy.

An app in the iOS Simulator runs on your Mac. For that app, the address `127.0.0.1` is the Mac. Other computers cannot connect to this address.

An app on an iPhone publishes the Bonjour service `_networktrail._tcp`. NetworkTrail finds it on the local network and connects to it, over Wi-Fi or a cable. Xcode is not necessary for this.

A NetworkTrail on the Mac of a colleague can find the same app. The app first sends its name and the path of the source file that calls `NetworkTrail.start()`. Only a Mac that has this file answers, and only then does the app send its requests.

CAUTION: The connection to an iPhone has no encryption. A person on the same network who records the traffic or imitates NetworkTrail can read the requests. Use a network that you trust, or a cable with Wi-Fi off.

## iPhone (physical device)

The snippet operates only in the Simulator. For an iPhone, add the Swift package to your app:

1. In NetworkTrail, click **Setup Snippet** and select **iPhone**. NetworkTrail shows these steps and has a copy button for each text.
2. In Xcode, add this repository as a Swift package (**Copy URL**), and add its product `NetworkTrailSDK` to your app target.
3. Add the import and the start call to the launch code of your app (**Copy Code**). Both are inside `#if DEBUG`.
4. Add the two entries to the `Info.plist` of your app (**Copy Entries**). iOS lets an app use Bonjour only with them.
5. Run a Debug build of your app on the iPhone. The Mac and the iPhone must use the same Wi-Fi network, or a cable.
6. The Mac and the iPhone each ask one time to find devices on local networks. Click **Allow**. The app shows in the sidebar.

If you clicked **Don't Allow**, you can change it:

- On the Mac: **System Settings > Privacy & Security > Local Network**
- On the iPhone: **Settings > Privacy & Security > Local Network**

## AI agents (MCP server)

`NetworkTrail.app` contains an MCP server. Through it, an AI agent on your Mac can read the captured requests. The agent cannot change or clear them.

1. In NetworkTrail, open **NetworkTrail > Settings…** and turn on **Enable MCP Server**.
2. Click the button for your client, and paste the text:

   | Client | Button | Paste into |
   |---|---|---|
   | Claude Code | **Copy Command** | Terminal |
   | Codex | **Copy Command** | Terminal |
   | Cursor | **Copy JSON** | `~/.cursor/mcp.json` |
   | Other clients | **Copy JSON** (Manual) | The MCP settings of the client |

   If the JSON file already contains other servers, do not replace the file. Add only the `networktrail` entry to `mcpServers`.
3. Start a new session in the client.
4. Ask a question, for example: "Which requests failed in my app, and why?"

Keep NetworkTrail open while the agent reads the requests.

The agent has three tools:

| Tool | Result |
|---|---|
| `list_apps` | The captured apps, with their device and number of requests |
| `list_requests` | The requests, newest first. The agent can filter them by app, URL text, status, failed, and slow. |
| `get_request` | One request and its response: headers, bodies, and error |

### What the agent can see

CAUTION: The agent can send the data that it reads to its AI provider. Turn on the MCP server only if you accept this.

- NetworkTrail finds a secret by its name, for example `Authorization`, `access_token`, or `password`. The agent always gets a mask for these values, also while **Show Secrets** is on.
- NetworkTrail does not mask other data, for example names, email addresses, IP addresses, or a token in a field with a different name.
- The agent does not get the requests to the hosts that you hide. It gets only their number.
- While NetworkTrail is paused, the agent does not get new requests. It gets them after you click **Resume**.

## Limits

- An iPhone app connects only to the Mac that built it. The source files of the app must still be on that Mac.
- Some company and guest Wi-Fi networks block Bonjour or connections between devices. Then use a cable.
- NetworkTrail shows only `URLSession` traffic.
- `NetworkTrail.app` must be in `/Applications`.
- Only one copy of NetworkTrail can receive traffic at a time. The other copies show an error.
- NetworkTrail uses port 43000. If another program uses this port, NetworkTrail shows an error. Quit that program, and then click **Retry**.
- NetworkTrail keeps the newest 10,000 requests and up to 500 MB of bodies. It removes older requests from the table.
- An AI agent gets only the first 16 KB of each body, and no images or binary data.
- If your app also contains Pulse, your app can stop with an error.

## Build from the source code

This is not necessary to use NetworkTrail. A Debug build does not update itself.

1. Open `NetworkTrail.xcworkspace` in Xcode.
2. Select the scheme **NetworkTrailMac** and the destination **My Mac**.
3. Build the app (**Product > Build**).
4. Copy `NetworkTrail.app` from the build folder to `/Applications`. The snippet loads a framework from that location.
5. Start `/Applications/NetworkTrail.app`.

To find the build folder, select **Product > Show Build Folder in Finder** in Xcode. The app is in `Products/Debug`.

## Report a bug or a crash

NetworkTrail does not send crash reports or captured data to a server. If you permit it, a release asks GitHub for a new version one time each day.

To report a problem, open a [bug report](https://github.com/ensarbaba/NetworkTrail/issues/new?template=bug_report.yml) on GitHub.

For a crash, add the crash report. macOS keeps each crash report in the Console app, in **Crash Reports**, and in `~/Library/Logs/DiagnosticReports`:

- The Mac app: `NetworkTrail-<date>.ips`
- Your iOS app in the Simulator: `<app name>-<date>.ips`

The issue is public. Before you send it, remove tokens, cookies, passwords, and private URLs from the report and from logs.

## Roadmap

Refer to [docs/roadmap.md](docs/roadmap.md).

## License

NetworkTrail uses the MIT License. Refer to [LICENSE](LICENSE). NetworkTrail contains code from Pulse, which also uses the MIT License. The MCP server contains the MCP Swift SDK, which uses the Apache License 2.0 and the MIT License. The updates use Sparkle, which uses the MIT License. Refer to [NOTICE](NOTICE).
