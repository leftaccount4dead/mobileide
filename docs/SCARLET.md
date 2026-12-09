# Installing the unsigned IPA with Scarlet

MobileIDE ships as an **unsigned** IPA. That is deliberate: the GitHub build
machine must never hold your Apple ID, certificate, or provisioning profile.

An unsigned IPA cannot launch on a normal iPhone by itself. Before installing,
it must be signed with a certificate and provisioning profile that iOS trusts.
Scarlet can import an IPA and apply your certificate; the exact screens differ
between Scarlet versions.

## 1. Download the IPA

1. Open the repository on GitHub and go to
   **[Releases](https://github.com/leftaccount4dead/mobileide/releases/latest)**.
2. Download `MobileIDE-unsigned.ipa` from the newest build.
3. Keep the matching `build-info.txt` (commit, build date, Xcode version, IPA
   contents); it helps if you report a bug.

If you want the test results or full build logs, open **Actions → iOS Build →
latest successful run** and download the `MobileIDE-ipa-<commit-sha>` artifact
instead. Unzip it to get the same `MobileIDE-unsigned.ipa`.

The app shows its build commit in **Settings → About**. Compare it with
`build-info.txt` to confirm which commit you installed.

## 2. Prepare signing material

You need one of:

- A development certificate plus a provisioning profile that includes your
  iPhone's UDID, or
- An enterprise/distribution certificate and profile you are authorized to use.

The profile must allow the bundle identifier **`dev.mobileide.MobileIDE`**, or
you must re-sign the app with a new bundle ID. A wildcard profile works only if
it covers this identifier.

MobileIDE does not request push notifications, App Groups, iCloud, or other
special entitlements, so a plain app profile is enough. It does use the local
network and the Keychain; both work with standard profiles.

## 3. Import into Scarlet

1. Put the IPA somewhere Scarlet can reach: Files, a download, or Scarlet's
   import/share extension.
2. Choose **Import IPA** (or share the IPA to Scarlet).
3. Select your certificate/profile when Scarlet asks for signing details.
4. Start the install and wait for the home-screen icon to appear.

If Scarlet shows a signing error, the problem is the certificate/profile, not
the IPA. Check that:

- the profile has not expired;
- the device UDID is in the profile;
- the profile's bundle ID matches `dev.mobileide.MobileIDE`;
- the certificate's private key is present in the signing setup;
- the IPA was not modified after signing.

## 4. Trust the app

On first launch iOS may block the app until you trust the signer:

**Settings → General → VPN & Device Management → Developer App → Trust**

The exact label depends on the certificate. With a free personal team the app
typically needs re-signing every 7 days; that limit comes from Apple, not from
MobileIDE.

## What is inside the IPA

```text
MobileIDE-unsigned.ipa
└── Payload/
    └── MobileIDE.app/
        ├── MobileIDE                 (Mach-O executable, arm64)
        ├── Info.plist
        ├── Assets.car
        ├── editor/                   (CodeMirror HTML/CSS/JS)
        └── ...
```

There is no `_CodeSignature` directory and no embedded provisioning profile.
That is expected for an unsigned build. A signer adds them.

## Why not publish a signed IPA?

A signed IPA contains a private key-backed identity and a provisioning profile
tied to specific devices. Publishing one would leak credentials and violate
Apple's terms. Signing on your own device keeps the identity under your control.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| "App is damaged" or immediate crash after install | Signature/profile mismatch; re-sign with a matching profile |
| Scarlet refuses the IPA | Profile does not cover the bundle ID, or the IPA was already altered |
| App installs but cannot open projects | The Files grant was revoked; re-open the folder from Projects |
| Editor pane is blank | The `editor/` folder was stripped by a signing tool; re-sign without removing resources |
| Provider test fails but the key is right | Base URL must be HTTPS and reachable from the iPhone; check the model ID and extra headers |
