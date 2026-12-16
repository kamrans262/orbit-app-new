# orbit_ui

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Android release signing

For normal local release builds, no custom signing configuration is required.
Flutter release mode uses Android's automatically managed debug signing key
when no custom signing settings are supplied:

```sh
flutter run --release
flutter build apk --release
```

The resulting APK is release-mode code but debug-signed, suitable for local
testing. For Play Store distribution or updates to an existing signed release,
use the appropriate official signing key instead.

Custom signing is optional. To enable it, create an untracked
`android/key.properties` file:

```properties
storeFile=/absolute/path/to/original-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

Relative storeFile paths are resolved from the android directory. On Windows,
use forward slashes in the properties file. Escape special characters according
to Java properties syntax. Never commit this file or the keystore.

CI and existing developer environments can also use
`ORBIT_ANDROID_KEYSTORE_PATH`, `ORBIT_ANDROID_KEYSTORE_PASSWORD`,
`ORBIT_ANDROID_KEY_ALIAS` and `ORBIT_ANDROID_KEY_PASSWORD`. Nonblank environment
values take precedence over local properties. If any custom signing settings
are supplied, all four must be valid. Leave all unset to use default signing.
The production application ID remains `com.orbit.orbit_app`.
