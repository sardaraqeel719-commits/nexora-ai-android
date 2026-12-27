# Android platform configuration

- Android application ID: `com.nexoraai.app`
- Flutter entry point: `lib/main.dart`
- Android build system: Gradle with Kotlin DSL
- Google Play Billing Flutter package: `in_app_purchase` (live purchases are not enabled)

## Build and validation

The GitHub Actions workflow generates the Gradle wrapper in its temporary build workspace, without modifying this source directory. It then runs Flutter analysis and tests, builds a debug AAB and APK, checks the APK archive, and verifies that its package ID is `com.nexoraai.app`.

For a local build, use an installed Flutter SDK and run:

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter build appbundle --debug
```

## Release readiness

The debug APK is for testing, not public distribution. Before publishing, configure a protected release-signing key, verify the application ID in Google Play Console, test on physical Android devices, configure production backend endpoints, and complete the Google Play Billing purchase-verification integration. Once an application ID is published, changing it creates a different Play Store app.
