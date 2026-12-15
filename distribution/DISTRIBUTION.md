# BattMan distribution

The current deliverable is an Apple-silicon-only preview DMG, containing BattMan.app, an Applications shortcut and Read Me.txt. It contains no user preferences or battery history. It does not install the developer's login LaunchAgent on another Mac.

Build with `./scripts/build.sh`, run `build/BattMan.app/Contents/MacOS/BattMan --self-test`, then package with `./scripts/package-dmg.sh`. The script verifies the app signature and DMG checksum and writes a SHA-256 file alongside the DMG. It refuses to overwrite an existing package.

## Public release

No valid code-signing identity was available on the development Mac on 2026-11-05. The preview app is therefore ad-hoc signed and the disk image is not notarized. It must not be advertised as Developer ID-signed or ready for normal Gatekeeper installation.

To prepare a public release, obtain a Developer ID Application identity through the Apple Developer Program, sign the app with hardened runtime and secure timestamp, sign the packaged DMG, submit it using `xcrun notarytool`, wait for acceptance, staple the ticket to the DMG, and validate installation on a clean Mac with a browser-downloaded copy. Keep credentials in Keychain, not in scripts or the repository. The included packaging script does not upload anything.

Apple's primary guidance:
- https://developer.apple.com/macos/distribution
- https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution

## Selling downloads

A notarized DMG can be delivered from a download page after payment; Mac App Store distribution is a separate route. The current application has no checkout, license-key validation, trial period, or automatic updater. None was added as part of packaging. Decide the sales and support model before adding those features. A license-key system is an optional product choice, not a prerequisite for creating a DMG.
