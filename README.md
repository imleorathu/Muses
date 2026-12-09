# Muses

Standalone Android music player built with Flutter, Dart, Rust, and Android Media3/Oboe.

## Identity
- **App Name**: Muses
- **Package / Application ID**: `com.musesapp.muses`
- **Flutter Package**: `muses`
- **Version**: `1.0.0+1`
- **Platform**: Android only

## Building

```bash
flutter pub get
dart scripts/gen_l10n.dart
flutter build apk --debug
flutter build apk --release
flutter build appbundle --release
```

### Release Signing
Create `android/key.properties` (never commit signing credentials) with:
```properties
storeFile=/path/to/muses-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=muses
keyPassword=YOUR_KEY_PASSWORD
```
Without `android/key.properties`, Gradle falls back to the Android debug keystore.

## License
Muses is licensed under LGPL-3.0-only (derived from the open-source Mornye project). See `LICENSE`, `COPYING`, and `NOTICE` for full license and third-party attribution.
