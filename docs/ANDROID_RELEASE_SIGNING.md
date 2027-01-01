# Android release signing (private credentials)

The Android app must never commit a keystore or signing password to this public repository. The release workflow reads credentials only from protected GitHub Actions repository secrets.

## One-time key creation

Create one long-lived upload/release keystore on a trusted computer and keep two encrypted backups in secure locations. Do not regenerate it for future app updates. Losing it can prevent updates signed with the same application identity.

Example command (choose your own strong passwords; do not reuse these placeholders):

```sh
keytool -genkeypair -v -keystore nexzin-release.jks -alias nexzin-release -keyalg RSA -keysize 4096 -validity 10000
```

Encode the keystore as one Base64 string locally:

```sh
base64 -w 0 nexzin-release.jks
```

On Windows PowerShell, use:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("nexzin-release.jks"))
```

## Required GitHub Actions repository secrets

In the repository settings, open **Secrets and variables → Actions → New repository secret** and add:

- `ANDROID_KEYSTORE_BASE64`: complete Base64 output of the JKS file
- `ANDROID_KEYSTORE_PASSWORD`: keystore password
- `ANDROID_KEY_ALIAS`: key alias (example: `nexzin-release`)
- `ANDROID_KEY_PASSWORD`: private-key password

Never paste these values into chat, an issue, source code, or a public commit.

## Firebase Google Sign-In

After the first release workflow succeeds, read the release certificate SHA-1 from the workflow log. Add that SHA-1 (and SHA-256) to the Android app with package name `com.nexoraai.app` in Firebase Project Settings, then download the refreshed `google-services.json` and replace `android/app/google-services.json` in the repository. This step is required to keep Google Sign-In working with the release signing identity. Do not remove the existing debug certificate while debug builds are still used.

## Build

Run **Actions → NEXZIN AI Release Signing → Run workflow**. The workflow runs Flutter analysis/tests, builds release APK and AAB, verifies both signatures, and uploads the artifacts for seven days.

A valid signature does not guarantee that Google Play Protect will stop showing a warning. Distribution source, app reputation, permissions, SDK behavior, and Play Protect's assessment also matter. Do not disable Play Protect or attempt to evade its checks.
