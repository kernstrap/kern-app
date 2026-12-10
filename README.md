# Kern

Kern is an offline health companion app for iPhone and Apple Watch. It pairs over Bluetooth with
a 4.0 or 5.0/MG strap, keeps everything on your phone in a local database, and computes recovery,
strain, HRV and sleep on the device. No account, no cloud, no telemetry.

## Build

Needs macOS with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
./Tools/bootstrap-nomic.sh   # installs the pinned on-device model into Vendor/Nomic
xcodegen generate
open Strand.xcodeproj        # scheme NOOPiOS for the phone app
```

Bundle identifiers come from `Config/BundleId.xcconfig` (`com.noopapp` by default). To build
under your own Apple ID without colliding with an installed copy, copy
`Config/BundleIdSecrets.example.xcconfig` to `Config/BundleIdSecrets.xcconfig` and set your own
`BUNDLE_ID_PREFIX` (and optionally `DEVELOPMENT_TEAM`). The secrets file is gitignored.

The Swift packages the app builds against live in `Packages/` in this repository.

## Notes

- The app is called Kern. Some internal names (targets, module names, bundle identifiers) still
  carry the project's original naming; they are not user-facing.
- An optional Oura import lane exists but is off unless you create
  `Strand/Oura/OuraSecrets.xcconfig` with your own OAuth values. Without that file the binary
  contains no Oura network code.
- Privacy policy and support: see [SECURITY.md](SECURITY.md), [DISCLAIMER.md](DISCLAIMER.md) and
  [SUPPORT.md](SUPPORT.md). Contact: kernstrap@pm.me.

## License

PolyForm Noncommercial 1.0.0. See [LICENSE](LICENSE), [NOTICE](NOTICE) and
[ATTRIBUTION.md](ATTRIBUTION.md).