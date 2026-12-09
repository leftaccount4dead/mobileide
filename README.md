# MobileIDE

[![iOS Build](https://github.com/leftaccount4dead/mobileide/actions/workflows/ios-build.yml/badge.svg)](https://github.com/leftaccount4dead/mobileide/actions/workflows/ios-build.yml)
[![Server CI](https://github.com/leftaccount4dead/mobileide/actions/workflows/server.yml/badge.svg)](https://github.com/leftaccount4dead/mobileide/actions/workflows/server.yml)
[![Latest IPA](https://img.shields.io/badge/latest%20IPA-download-blue)](https://github.com/leftaccount4dead/mobileide/releases/latest)

A native iPhone IDE that feels like a desktop editor: file tree, CodeMirror 6
editor, multi-file tabs, find and replace, agentic AI with your own provider,
Git, and a companion-server mode for a real shell.

MobileIDE is built and shipped as an **unsigned IPA** by GitHub Actions. There is
no App Store listing, no paid Apple Developer account requirement, and no
signing material in this repository. You sign the IPA yourself before installing
it on a device.

## Download a build

Every successful `main` build is published as a GitHub Release:

**[github.com/leftaccount4dead/mobileide/releases/latest](https://github.com/leftaccount4dead/mobileide/releases/latest)**

The release contains `MobileIDE-unsigned.ipa` and `build-info.txt` (commit SHA,
Xcode version, build date, IPA contents). The same files, plus full logs and
test results, are attached to the workflow run as artifacts. The installed app's
commit is shown in **Settings → About**, so you can always tell which build is
running.

## What works

| Area | Status | Notes |
| --- | --- | --- |
| Projects | Working | Create a folder, open a folder from Files, ZIP import, rename/forget, multiple projects |
| Editor | Working | CodeMirror 6, syntax highlighting, line numbers, tabs, find/replace, find-in-files, diff view, undo/redo |
| AI providers | Working | OpenAI- and Anthropic-compatible endpoints, custom base URL, model ID, headers, temperature, context limit, connection test, model fetch, token/cost display, configurable client identity for gateways |
| AI agent | Working | Read/search/create/edit/delete tools, approval prompts, multi-file changes, per-action permissions, chat history |
| Git | Working | libgit2 on device for local projects; whitelisted git commands on cloud workspaces |
| Terminal | Partial by design | Real PTY only in cloud mode; local projects get a sandboxed file interpreter |
| Cloud workspaces | Requires `server/` | Self-hosted companion server, bearer-token auth |

The local terminal is not a Unix shell. iOS cannot execute `node`, `python`,
compilers, or arbitrary binaries from a project folder. MobileIDE says so
explicitly instead of failing silently. Use a cloud workspace for real builds,
servers, and package managers.

## Where your files live

On first launch MobileIDE creates a real folder in its Documents directory:

```text
Files → On My iPhone → MobileIDE → Projects
```

That folder is registered as the **On My iPhone** project, and **New project**
creates new folders inside it by default. You can also add folders there from
the Files app and open them with **Open folder**. Everything is edited in place;
no copies are made and nothing is uploaded.

The location depends on `UIFileSharingEnabled` and
`LSSupportsOpeningDocumentsInPlace` in `Info.plist`, both of which are enabled.
Inside the app, the same folder is listed as a project so you can reach it
without the picker.

## Install on an iPhone

You need an IPA and a way to sign it with a certificate your iPhone trusts.

1. Open **[Releases](https://github.com/leftaccount4dead/mobileide/releases/latest)**
   and download `MobileIDE-unsigned.ipa` from the newest build, or grab the
   `MobileIDE-ipa-<commit>` artifact from the latest successful **iOS Build** run.
2. If you used an artifact, unzip it to get `MobileIDE-unsigned.ipa`.
3. Import `MobileIDE-unsigned.ipa` into your installer (for example Scarlet).
4. Because the IPA is unsigned, you must provide your own signing certificate
   and provisioning profile in the installer, or re-sign the IPA with your own
   tooling first. Without a certificate the app will not launch.
5. Trust the signing certificate in **Settings → General → VPN & Device
   Management** if iOS asks.

Detailed steps, the expected `Payload/` layout, and common signing errors are in
[docs/SCARLET.md](docs/SCARLET.md).

The IPA is unsigned on purpose: build machines must never hold your signing
identity. The app has no App Store Connect integration and no in-app purchases.

## Build without a Mac

Every push to `main` runs `.github/workflows/ios-build.yml` on a macOS runner. It:

1. Checks that the committed Xcode project matches `Scripts/generate-project.py`.
2. Resolves Swift packages.
3. Runs unit tests on the iOS Simulator.
4. Builds the app for `iphoneos` with code signing disabled.
5. Packages `Payload/MobileIDE.app` into `MobileIDE-unsigned.ipa`.
6. Uploads the IPA, `build-info.txt`, test results, and build/test logs as
   workflow artifacts.

You can also start it manually from the Actions tab (`workflow_dispatch`). The
build log records the commit SHA, configuration, Xcode version, and artifact
contents.

If the workflow run fails, download the `MobileIDE-logs-*` artifact. It contains
the full `xcodebuild` output.

### Building locally on a Mac (optional)

```bash
python3 Scripts/generate-project.py
xcodebuild -resolvePackageDependencies -project MobileIDE.xcodeproj -scheme MobileIDE
xcodebuild build -project MobileIDE.xcodeproj -scheme MobileIDE \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO
```

The Xcode project is generated, not hand-edited. After adding or removing files,
regenerate it and commit the result:

```bash
python3 Scripts/generate-project.py
python3 Scripts/generate-project.py --check
```

## Repository layout

```text
MobileIDE/                 SwiftUI app (iOS 16+)
  App/                     App entry point, root tabs, wiring
  Design/                  Dark/light design system
  Models/                  Projects, files, providers, chat, diffs
  Services/                SQLite, Keychain, file IO, workspace, AI, Git, cloud
  Features/                Projects, editor, agent, terminal, settings, Git
  Resources/editor/        Prebuilt CodeMirror bundle (committed)
  Support/                 Info.plist, document pickers
MobileIDETests/            Unit tests (diff, paths, shell tokenizer, language mapping)
web/editor/                CodeMirror source and esbuild build script
Scripts/generate-project.py  Deterministic Xcode project generator
server/                    Self-hosted companion server for cloud workspaces
docs/                      Setup, sideloading, cloud, architecture
.github/workflows/         macOS build + unsigned IPA pipeline
```

## Editor bundle

`MobileIDE/Resources/editor/` is committed so CI builds the app without Node.
The bundle is produced from `web/editor/`:

```bash
cd web/editor
npm install
npm run build
```

Commit the regenerated files under `MobileIDE/Resources/editor/`. The
`VERSION.txt` file records the CodeMirror package versions.

## Providers that reject unknown clients

Some relay services only accept traffic from a short list of coding clients and
answer anything else with a "client not supported" notice. Each provider has a
**Client identity** setting under Settings → AI providers → Edit:

- **MobileIDE** (default) identifies honestly.
- **OpenCode**, **Codex CLI**, **Claude Code** send the matching CLI User-Agent.
- **Custom User-Agent** sends exactly the string you type.

Extra headers can override the User-Agent too. Only use an identity the provider
actually permits; if a gateway is meant for another client, use that client or
ask the provider for an API key for your own app.

## Data and backups

Everything MobileIDE stores — projects, providers, chats and settings — lives in
the app container. In-place updates and re-signing keep it, and schema changes
are additive migrations, so older data keeps loading.

On top of that the app writes a snapshot at launch and whenever it backgrounds:

```text
Files → On My iPhone → MobileIDE → Backups/MobileIDE-<date>-<commit>.zip
Files → On My iPhone → MobileIDE → MobileIDE-Backup.zip
```

The newest five snapshots are kept. Settings → **Data & backups** can create a
snapshot, restore one in place, or restore a backup picked from Files. If the
database is ever empty while a snapshot exists, the app offers to restore it at
launch.

Snapshots survive updates but not uninstalling. Copy `MobileIDE-Backup.zip` to
iCloud Drive before deleting the app, then restore it from Files afterwards.

## Security model

- Provider keys are stored in the iOS Keychain, never in SQLite, logs, or crash
  messages.
- Project file access is limited to the folder the user picked. Paths are
  validated before every read, write, move, and delete.
- The agent proposes changes first. Writes and deletes follow the permissions
  you configure; a change preview can be accepted or rejected per file.
- Cloud workspaces require HTTPS by default and a bearer token. The token is
  stored in the Keychain.
- The GitHub workflow has no signing secrets. Do not add `.p12`, `.mobileprovision`,
  `.p8`, or private keys to this repository.

## Known limitations

- The app is iPhone-only and designed for iOS 16 or later.
- The local terminal cannot run desktop binaries. This is an iOS sandbox limit,
  not a bug.
- CodeMirror syntax highlighting covers common web, systems, and scripting
  languages; unsupported extensions fall back to plain text.
- Git on device supports status, staging, commits, branches, and history.
  Credentialed push/pull runs through the cloud workspace.
- The IPA is unsigned. Installation depends entirely on your own signing setup.

## License

See [LICENSE](LICENSE). Third-party components retain their own licenses:
CodeMirror (MIT), libgit2 (GPL-2.0 with linking exception), ZIPFoundation (MIT).
