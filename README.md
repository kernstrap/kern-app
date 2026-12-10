<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Kern icon">
</p>

<h1 align="center">Kern</h1>

<p align="center">
  <b>Your strap, your phone, nothing else.</b><br>
  A free, offline companion app for 4.0, 5.0 and MG straps on iPhone.
</p>

<p align="center">
  <a href="https://github.com/kernstrap/kern-app/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/kernstrap/kern-app?label=release&color=5856D6"></a>
  <img alt="iOS 17+" src="https://img.shields.io/badge/iOS-17%2B-1E96D7">
  <img alt="No account" src="https://img.shields.io/badge/account-none-FF2D55">
  <img alt="Offline" src="https://img.shields.io/badge/data-stays%20on%20your%20phone-FF7014">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-PolyForm%20NC%201.0-555"></a>
</p>

<p align="center">
  <a href="https://kernstrap.github.io">Website</a> ·
  <a href="https://github.com/kernstrap/kern-app/releases/latest">Download</a> ·
  <a href="https://kernstrap.github.io/privacy/">Privacy</a> ·
  <a href="https://github.com/kernstrap/kern-core">Core packages</a> ·
  <a href="https://github.com/kernstrap/kern-server">Server</a>
</p>

<p align="center">
  <img src="docs/images/home.jpg" width="200" alt="Home">
  <img src="docs/images/sleep.jpg" width="200" alt="Sleep">
  <img src="docs/images/strain.jpg" width="200" alt="Strain">
  <img src="docs/images/health.jpg" width="200" alt="Health">
</p>

Kern pairs with your strap over Bluetooth, stores every reading in a database on your iPhone and
works out recovery, strain, HRV and sleep right there. There is no account to make, no server it
needs and nothing it reports back. Turn on airplane mode and it keeps working.

## What it does

| | |
|---|---|
| **Recovery** | A morning score from overnight HRV, resting heart rate, breathing and skin temperature, set against your own baseline. |
| **Sleep** | Stages, timing, consistency and sleep need, worked out from the strap's heart and motion data. Fix a night by hand when it got it wrong. |
| **Strain and workouts** | Daily load, heart-rate zones, detected workouts, a strength log and training load over weeks. |
| **Health** | Heart rate, HRV, SpO₂, skin temperature and breathing trends, with ECG on MG straps (not a diagnosis). |
| **Energy and steps** | Calories burned and steps counted from the strap, with Apple Health as an optional second source. |
| **Noticed** | One running list of everything Kern spotted: a high resting heart rate, a short night, a new personal best. |
| **Progress** | Weekly and monthly reports, goals and long-term trends. |
| **Widgets** | Home and Lock Screen widgets for today's scores, sleep, heart and steps (in the full IPA). |
| **Apple Watch** | A watch app with today's scores, live heart rate and workouts, plus complications (in the full IPA). Not yet tested on a real watch. |

<p align="center">
  <img src="docs/images/noticed.jpg" width="200" alt="Noticed">
  <img src="docs/images/progress.jpg" width="200" alt="Progress">
</p>

## Private by design

- Everything is stored on your phone. Backups are files you export yourself.
- No sign-in, no analytics, no crash reporting, no ads.
- Optional extras (Apple Health, an on-device assistant, syncing to a server you run yourself)
  are off until you turn them on. Data synced to your own server is sealed on the phone
  (AES-256-GCM) before it leaves; the server cannot read it.
- The one thing that goes out by default is the weather on Home and on workouts: it asks
  Open-Meteo for your place rounded to about a kilometre. Food search, exercise pictures and the
  AI coach only go online when you use them (the coach with your own API key).
- The app never updates your strap's firmware and sends only reversible commands.

## Install

Kern is not on the App Store. Each [release](https://github.com/kernstrap/kern-app/releases)
carries two IPA files:

| File | For |
|---|---|
| `Kern-<version>.ipa` | AltStore, SideStore, Sideloadly and most sideloading tools. |
| `Kern-<version>-full.ipa` | The same app with the widgets and the Apple Watch app included. Needs a paid developer account to sign. |

Sign and install the IPA with the tool of your choice under your own Apple ID. Then open Kern,
follow the pairing steps and keep the strap close while it syncs its history the first time.

## Build from source

Needs a Mac with Xcode 26 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone https://github.com/kernstrap/kern-app.git && cd kern-app
./Tools/bootstrap-nomic.sh      # fetches the pinned llama runtime and on-device model
cp Config/BundleIdSecrets.example.xcconfig Config/BundleIdSecrets.xcconfig
# set BUNDLE_ID_PREFIX (and optionally DEVELOPMENT_TEAM) in that file
xcodegen generate
open Strand.xcodeproj           # scheme NOOPiOS is the phone app
```

To make IPAs from an unsigned Release build:

```sh
xcodebuild -project Strand.xcodeproj -scheme NOOPiOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
Tools/package-ios-ipas.sh build/Build/Products/Release-iphoneos/*.app Kern.ipa Kern-full.ipa
```

The Swift packages the app builds on are in `Packages/`; they are also published on their own as
[kern-core](https://github.com/kernstrap/kern-core), where they build and test with plain
`swift test`.

<details>
<summary>Notes for builders</summary>

- Target, module and bundle names still carry the project's original naming. They are not shown
  to users.
- An optional Oura import lane exists but stays out of the binary unless you create
  `Strand/Oura/OuraSecrets.xcconfig` with your own OAuth values.
- `Fixtures/` holds the test inputs shared with kern-core.

</details>

## The Kern repositories

| Repository | What is in it |
|---|---|
| **kern-app** (this one) | The iPhone, Apple Watch and widget app. |
| [kern-core](https://github.com/kernstrap/kern-core) | Protocol, storage and analysis packages. Pure Swift, no UI. |
| [kern-server](https://github.com/kernstrap/kern-server) | An optional self-hosted sync server, dashboard and problem-report inbox. |

## Credits

Kern builds on the open-source NOOP project and the NOOP Forge fork, and on the community
protocol work listed in [ATTRIBUTION.md](ATTRIBUTION.md). Kern is independent and is not
affiliated with or endorsed by any strap maker.

## Contact

Questions, bugs and security reports: **kernstrap@pm.me**. See [SUPPORT.md](SUPPORT.md) and
[SECURITY.md](SECURITY.md).

## License

[PolyForm Noncommercial 1.0.0](LICENSE). Free to use, change and share for any noncommercial
purpose. See [NOTICE](NOTICE) and [ATTRIBUTION.md](ATTRIBUTION.md).
