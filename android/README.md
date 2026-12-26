# Android platform configuration

- Android application ID: `com.nexoraai.app`
- Flutter entry point: `lib/main.dart`
- Google Play Billing Flutter package: `in_app_purchase`

This directory contains the initial Android Gradle/Kotlin/manifest configuration. It is a source scaffold, not yet a verified Android build. Generate the Gradle wrapper scripts and wrapper JAR with the installed Flutter SDK (for example, `flutter create --platforms=android .` after reviewing the generated files), then run `flutter pub get`, `flutter analyze`, and `flutter build appbundle`.

Before publishing, confirm the application ID in Google Play Console. Once an application ID is published, changing it creates a different Play Store app.
