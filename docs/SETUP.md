# Setup and development

## Requirements

- An iPhone on iOS 16 or later for running the app.
- A GitHub account for the build pipeline. **You do not need a Mac.**
- Optional: a Mac with Xcode 16 to build locally, and Node.js 18+ only if you
  change the CodeMirror bundle.

The repository intentionally contains no signing certificates, provisioning
profiles, `.p8` keys, or App Store Connect credentials.

## Build in GitHub Actions

Push to `main` or run **Actions → iOS Build → Run workflow**.

The workflow:

- verifies `MobileIDE.xcodeproj` matches `Scripts/generate-project.py`;
- resolves `GitKit` (libgit2) and `ZIPFoundation`;
- runs `xcodebuild test` on an iPhone 16 simulator;
- builds for `iphoneos` with `CODE_SIGNING_ALLOWED=NO`;
- creates `MobileIDE-unsigned.ipa` with a `Payload/MobileIDE.app` layout;
- uploads the IPA, logs, test results, and `build-info.txt`;
- publishes a `build-<run-number>` GitHub Release with the IPA and build info.

Download the IPA from **[Releases](https://github.com/leftaccount4dead/mobileide/releases/latest)**.
Use the run's **Artifacts** section when you also need logs and test results.
See [SCARLET.md](SCARLET.md) for installing it with your own signing certificate.

## Project generation

`MobileIDE.xcodeproj` is a committed artifact. Do not edit it by hand.

```bash
python3 Scripts/generate-project.py          # rewrite project + scheme
python3 Scripts/generate-project.py --check  # CI-style drift check
```

The generator walks `MobileIDE/` and `MobileIDETests/`, assigns deterministic
object IDs, links the Swift packages, and writes the shared scheme. Add a file,
run the generator, then commit both the file and the project.

If you add a top-level source directory, no generator edit is needed. If you add
a Swift package, add it to `PACKAGES` in `Scripts/generate-project.py`.

## Local Mac build

```bash
xcodebuild -resolvePackageDependencies -project MobileIDE.xcodeproj -scheme MobileIDE
xcodebuild test -project MobileIDE.xcodeproj -scheme MobileIDE \
  -destination 'platform=iOS Simulator,name=iPhone 16'
xcodebuild build -project MobileIDE.xcodeproj -scheme MobileIDE \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO
```

To run on a physical iPhone from Xcode, select your team under **Signing &
Capabilities**, choose a unique bundle identifier, and let Xcode create a
profile. The committed bundle ID is `dev.mobileide.MobileIDE`.

## Editor bundle

The app loads CodeMirror from `MobileIDE/Resources/editor/` as a folder
reference, so the files must exist in the repository.

```bash
cd web/editor
npm install
npm run build
cd ../..
git status MobileIDE/Resources/editor
```

Commit the regenerated bundle when CodeMirror or the bridge changes.

## Tests

```bash
xcodebuild test -project MobileIDE.xcodeproj -scheme MobileIDE \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

Current unit coverage focuses on pure logic:

- `LineDiff` insertion/removal/replacement counting and unified output;
- `AgentPath` normalization and traversal rejection;
- `LocalShell.tokenize` quoting;
- language detection;
- settings Codable round-trip.

Anything involving `WKWebView`, Keychain, or a real device must be tested
manually.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| `Missing package product 'GitKit'` | Regenerate the project; the package requirement must be `exactVersion` with `version` |
| Project drift in CI | Run `python3 Scripts/generate-project.py` and commit the result |
| Simulator not found | Change the destination to a simulator installed on the runner |
| Blank editor | Check that `MobileIDE/Resources/editor/index.html` and `editor.js` are committed |
| Unsigned IPA will not install | Expected; sign it first (see SCARLET.md) |
