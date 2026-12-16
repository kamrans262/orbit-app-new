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

The production application ID is `com.orbit.orbit_app`. Use the original release
keystore; a new or debug key cannot replace the signing identity of an existing
distribution.

For local builds, create an untracked `android/key.properties` file:

```properties
storeFile=/absolute/path/to/original-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

Relative storeFile paths are resolved from the android directory. On Windows,
use forward slashes in the properties file. Escape special characters according
to Java properties syntax. Never commit this file or the keystore.

CI and existing developer environments can still use
`ORBIT_ANDROID_KEYSTORE_PATH`, `ORBIT_ANDROID_KEYSTORE_PASSWORD`,
`ORBIT_ANDROID_KEY_ALIAS` and `ORBIT_ANDROID_KEY_PASSWORD`. Nonblank environment
values take precedence over local properties. Unset stale overrides if needed.
The optional `ORBIT_ANDROID_APPLICATION_ID` override must match the production
ID for release builds.

Run `flutter build apk --release` from the project root. Release tasks report
missing signing settings or a nonexistent keystore before packaging; Android
Gradle signing validation still checks the actual credentials.
