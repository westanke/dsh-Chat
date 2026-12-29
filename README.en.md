# dsh-Chat

<p align="center">
  <strong>Control DeepSeek Harness from your phone: follow sessions, keep chatting, tap approvals and manage files — no public IP needed.</strong><br>
  Native client in one Flutter codebase for Android, iOS and HarmonyOS; connect to your own
  <a href="https://github.com/westanke/dsh-remote-bridge">dsh-remote-bridge</a>,
  with chats, sessions and files staying on your machine.
</p>

<p align="center">
  <img src="assets/promo-16x9.en.png" alt="dsh-Chat main screens (illustrative)" width="100%">
</p>

<p align="center">
  <a href="https://gitee.com/westanke/dsh-Chat/releases/tag/v3.4.0"><code>Download v3.4.0 · APK / HAP</code></a>
</p>

<p align="center">
  <a href="./README.md">中文</a> ·
  <img alt="Version" src="https://img.shields.io/badge/version-3.4.0-087f8c">
  <img alt="License" src="https://img.shields.io/badge/license-AGPL--3.0-2da44e">
  <img alt="Platforms" src="https://img.shields.io/badge/platform-Android%20%7C%20iOS%20%7C%20HarmonyOS-586069">
  <img alt="Built with Flutter" src="https://img.shields.io/badge/built%20with-Flutter-02569B">
  <a href="https://github.com/westanke/dsh-Chat/actions/workflows/ci.yml"><img
     alt="CI" src="https://github.com/westanke/dsh-Chat/actions/workflows/ci.yml/badge.svg"></a>
</p>

`dsh-Chat` is the phone client for [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge).
Connect directly on the same network, or over a relay / tunnel when away — no public IP or port forwarding.
Follow sessions, keep chatting, tap approvals and manage files, with streaming output and tool calls in real time.
All sessions, history and file metadata go over WS `/ws/mobile` frames (subprotocol `dsh-mobile-v1`,
`hello.protocol=3`); only a few byte routes (`/roots/{id}/content`, `/attachments/{id}`, `/image-handoff`,
`/roots/{id}/entries` directory pages) remain REST exceptions. This repository only consumes the protocol;
the source of truth lives in the bridge repository's `docs/api/`.

**Who it is for**: people who use DSH as their main tool but do not want to be tied to the desk.
The phone is a display and input surface; chats, workspace and files stay on your own machine. The
bridge listens on loopback by default, so installing a client does not expose the machine by itself.

**Boundary**: this is not a fork of any official client. It does not connect to official servers and
does not reuse their icons, fonts or binaries. Visual measurements follow the official app (see
[`docs/design-tokens.md`](docs/design-tokens.md)), but all branding — launch mark, display name,
bundle id — belongs to this project.

## What it looks like

<p align="center">
  <a href="assets/screenshots/chat.png"><img src="assets/screenshots/chat.png" width="270" alt="New chat: working directory, suggestion cards and the composer"></a>
  <a href="assets/screenshots/sessions.png"><img src="assets/screenshots/sessions.png" width="270" alt="Session drawer: search, groups and filters"></a>
  <a href="assets/screenshots/settings.png"><img src="assets/screenshots/settings.png" width="270" alt="Settings: six collapsible sections"></a>
</p>

Left: new chat with working directory, suggestion cards and composer; middle: session drawer with search, date
groups and filters; right: settings with six collapsible sections. All three are full screens scaled
proportionally, not cropped. Screenshots are from HarmonyOS hardware (API 26); unverified features are never
marked as done.

## Features

- **Streaming chat**: renders `chat.message.delta`, reloads history after `committed`, and debounces
  external writes.
- **Markdown**: headings, nested/task lists, fenced code (Atom One Light, language label, copy),
  full-width tables, quotes, inline/block math and link badges.
- **Tool calls and process groups**: official-style titles, parameter summaries, five states and per-tool
  detail views; consecutive calls collapse into one header with four detail levels.
- **Thinking stream**: breathing dot ring and a three-line live window; collapses to a summary when the
  answer starts, expands to Markdown on tap.
- **Changed / generated files**: per-file `+N −M` diffs and generated-file thumbnails at the end of a turn.
- **Composer**: up to six images, `@` references to workspace files and past sessions, `/` commands, a
  persistent task strip, and per-session drafts that survive session switching.
- **Injected context visible**: runtime-context / skill-catalog injections appear as a collapsed
  “Context · <kind>” block that expands to the body.
- **Visible waiting and retries**: typing dots before the first token; an expandable “retried model
  request (1/5)” row when the kernel retries.
- **Endpoint probing on reconnect**: LAN, virtual networks (Tailscale etc.), Cloudflare tunnel and direct
  IPv6 can all be candidates; the app probes them and picks the fastest reachable one, with backoff
  1→2→4→8→16s capped at 30s. **iroh tunnel** (experimental) punches a direct path and falls back to a relay.
- **Multiple bridges and device capabilities**: several bridges on one Gitee account can be listed and
  switched; local notifications, TTS, system sharing, photo picker, file opening, dark mode and drawer;
  Android supports in-app download/install.

## Platform support

| Platform | Status |
|---|---|
| **Android** | **Verified on Android hardware**: pairing (incl. Gitee-token auto-discovery of servers), auto-reconnect, streaming, Markdown, tool details, process groups, thinking, question cards, drawer, dark mode and sharing; BeyondTunnel virtual network and iroh both verified |
| **iOS** | Native bridge covers IANA time zone, private directory, notifications, TTS, sharing, image picker, file opening and device-tool channels; CI builds an unsigned IPA. **Not verified on an iPhone**; updates go through the App Store |
| **HarmonyOS** | **Flutter-OH build verified on HarmonyOS hardware** (API 26, HUAWEI Mate X6): pairing, chat, sessions, sharing, TTS, picker and notifications (including tap-to-return) passed; BeyondTunnel virtual network and in-process iroh tunnel work. Release distribution needs an AGC certificate/profile |

Current version: `app/pubspec.yaml` is `3.4.0+86`, tag `v3.4.0` (minor: adapts to DSH 0.4.0-rc.1 and bridge 4.5.2 — environment and roots frames, collapsed context block, removal of six retired REST fallbacks; pairs with bridge ≥ 4.5.2, older bridges connect but new capabilities stay hidden by capability bits).

Protocol baseline: **bridge ≥ 3.0.0** (subprotocol `dsh-mobile-v1` / `hello.protocol=3`), minimum DSH kernel
**`0.3.0-rc.1`**; DSH 0.4.0 kernels need bridge ≥ 4.5.2. Deployments below `0.3.0-rc.1` should use the previous
release `v1.0.64`; rollback and compatibility history is in
[`docs/project/HISTORY.md`](docs/project/HISTORY.md). The bridge README is authoritative for protocol and kernel requirements.

Unverified features are never marked as done. On-device screenshots are the only acceptance evidence.

## Download and install

Latest **v3.4.0** (Gitee primary; GitHub mirrors the same tag):

| Artifact | Size | SHA-256 |
|---|---|---|
| [APK](https://gitee.com/westanke/dsh-Chat/releases/download/v3.3.1/dsh-Chat-v3.3.1.apk) | 18,751,999 bytes | `803e21b1ee8549cb8418775b018775e0c0765a09ab38f67db139df5c83301078` |
| [HAP](https://gitee.com/westanke/dsh-Chat/releases/download/v3.3.1/dsh-Chat-v3.3.1-unsigned.hap) | 46,479,514 bytes | `ef558d2ab838725086539b50eaa317af05c50de2c57f9585e263eff4c7628c91` (unsigned, for local verification) |
| [APP](https://gitee.com/westanke/dsh-Chat/releases/download/v3.3.1/dsh-Chat-v3.3.1-harmony.app) | 21,749,544 bytes | `579914ccd5deeca8e31bf00511c4c9c6cd2fedab479dff4d72cb302097bc281f` |

- Android: install the APK directly. Some Android builds show a risk-interception page; confirm and continue.
- HarmonyOS: the `.app` is the store package (signed with the release cert, published on AppGallery); the
  `.hap` is an installer and must be signed by a certificate the device trusts — for development use
  `scripts/sign-hap.sh`.
- iOS: no App Store build yet. Build an unsigned IPA from source on macOS or in GitHub Actions.
- History and all checksums: [Gitee Releases](https://gitee.com/westanke/dsh-Chat/releases) and
  [GitHub Releases](https://github.com/westanke/dsh-Chat/releases).

> The version in [`app/pubspec.yaml`](app/pubspec.yaml) is authoritative.

## First connection

1. Install and enable [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge)
   (protocol baseline **≥ 3.0.0**, subprotocol `dsh-mobile-v1` / `hello.protocol=3`; DSH 0.4.0 kernels need
   bridge ≥ 4.5.2) on the desktop, then open **Phone settings → Remote access**.
2. On the phone, open dsh-Chat and enter the bridge URL, e.g. `http://<host>:3090`
   (IPv6: `http://[<IPv6>]:3090`). On Android you can also run
   `adb reverse tcp:3090 tcp:3090` and use `http://127.0.0.1:3090`.
3. Paste the one-time pairing code and tap **Pair and connect**. Credentials are stored locally and
   the app reconnects automatically afterwards.
4. If the bridge runs the rendezvous service (**Phone settings → Public services → Rendezvous**), you can
   skip steps 2 and 3: tap **Fetch address with Gitee account**, sign in with the same Gitee account, and
   the app pulls the address and pairs itself; with several bridges on the account it asks which one first.

## iroh tunnel (experimental, no public IP needed)

IPv6 direct, the Cloudflare tunnel and port mapping all require inbound reachability. iroh does the
opposite: both sides dial out. Use it when the phone is on cellular, the home line is CGNAT and there is no
public IPv6 prefix.

1. Desktop: turn on **Phone settings → iroh tunnel** (the bridge ensures `iroh-serve` is present and verified).
2. Phone: turn on **Settings → Connection & devices → iroh tunnel** — nothing to fill in. The app starts the
   tunnel in-process and treats `127.0.0.1:<port>` as the bridge URL, so the protocol layer is unchanged.
3. To check: if the address after “connected” in settings is `127.0.0.1:<port>`, you are on the tunnel;
   otherwise the address list is used. The tunnel falls back automatically when it cannot start.

Three relay modes: public relay (default, n0-hosted with mostly overseas nodes) / self-hosted relay
(must be `https://`) / no relay (direct only). Android uses JNI; HarmonyOS and iOS use `dart:ffi` — all
three are in-process; iOS builds a static library via `scripts/build-iroh-ios.sh`.

## Remote access over IPv6 (optional)

Away from your LAN there are two ways to reach the bridge: the Cloudflare tunnel built into
`dsh-remote-bridge`, or a **direct IPv6 connection**. Key points: the ONT's WAN must be IPv4/IPv6 dual stack;
only open TCP 3090 and keep the **IPv6 firewall enabled**; pin the computer's IPv6 suffix; enter
`http://[<computer IPv6>]:3090` (brackets required). Full steps, the ONT menu table and security notes are in
[`docs/project/IPV6.md`](docs/project/IPV6.md).

## Build from source

You need Flutter-OH `3.50.0+ohos-1.4.3`, the Android SDK and JDK 17; building the HarmonyOS HAP also
needs HarmonyOS SDK API 26. The SDKs are not bundled in this repository.

```sh
cd app
flutter pub get
flutter analyze
flutter test                # full flutter test

flutter build apk --release --target-platform android-arm64
flutter build hap --release --no-codesign
```

- Use **Flutter-OH**. Upstream stable lacks `TargetPlatform.ohos`, so the material_ui/cupertino_ui
  ohos forks do not compile.
- iOS on macOS: `flutter build ios --release --no-codesign`, then zip `Runner.app/Payload` into an
  unsigned IPA. The CI `macos-15` job already does this.

## Documentation

| File | What it records |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Engineering rules; read before changing anything |
| [`docs/STRUCTURE.md`](docs/STRUCTURE.md) | Directory/file inventory, protocol references, protocol pitfalls |
| [`docs/design-tokens.md`](docs/design-tokens.md) | Single source of truth for colors/sizes/spacing |
| [`docs/project/README.md`](docs/project/README.md) | Project documentation index and planned docs |
| [`docs/project/RELEASE.md`](docs/project/RELEASE.md) | Build, sign, release and read-back on all three platforms |
| [`docs/project/PITFALLS.md`](docs/project/PITFALLS.md) | Pitfall ledger (trigger words are the titles) |
| [`docs/project/HISTORY.md`](docs/project/HISTORY.md) | Version milestones, rollback and compatibility history |
| [`docs/project/IPV6.md`](docs/project/IPV6.md) | Full IPv6 direct-connection guide |

## Known limitations

- **iOS is not device-verified**: the bridge is implemented and CI builds, but notification taps,
  TTS quality and photo/file permissions still need an iPhone. iOS does not allow in-app installs;
  updates point to the App Store.
- **HarmonyOS release signing**: a release HAP signed with the project certificate can fail with
  `signature verification failed due to not trusted app source` on some devices. Distribution needs
  an AGC certificate/profile.
- **Toolchain is pinned**: all three platforms share the Flutter-OH SDK; replacing it with upstream
  stable breaks the ohos forks.
- **Updates**: only Android supports in-app download/install; iOS and HarmonyOS use their stores.

## Repositories

| Site | URL | Role |
|---|---|---|
| Gitee | <https://gitee.com/westanke/dsh-Chat> | Primary |
| AtomGit | <https://atomgit.com/westanke163/dsh-Chat> | Backup |
| GitHub | <https://github.com/westanke/dsh-Chat> | Automatic mirror; do not push by hand |

## Sibling projects

- [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge) — the upstream desktop plugin
  (WS frames + a few REST byte routes + phone settings panel); its protocol and minimum version are
  authoritative (protocol baseline ≥ 3.0.0 / `hello.protocol=3`, DSH 0.4.0 kernels need ≥ 4.5.2).
- [`dsh-companion`](https://github.com/westanke/dsh-companion) — the Kotlin/Compose client in the same
  ecosystem, sharing the same bridge protocol. **No longer maintained or updated**; kept for historical
  reference only.

## License

[GNU Affero General Public License v3.0](LICENSE).
