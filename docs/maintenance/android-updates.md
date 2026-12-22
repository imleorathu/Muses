# Muses Android updates

The first updater-enabled APK must be installed manually over an older Muses
build. Retain the original application ID and production signing key. Never
uninstall or clear data to work around an incompatible package.

## Publish a stable update

1. Increment both the three-part version and the build number in
   `pubspec.yaml`. Choose a number higher than **every** previous production
   and test APK code, including architecture offsets. Check the generated
   manifest before publishing. Keep the About fallback in
   `lib/constants/app_info.dart` aligned.
2. With JDK 25, `ANDROID_HOME` and the existing ignored signing configuration
   set up, run `bash scripts/build_update.sh build/update-assets`. Use an
   unused destination. The script builds the two production ARM variants
   and the combined ARM APK. It never uploads files.
3. Inspect the signed inventory and actual APKs. Test on a device with
   existing data. Write the user-visible release notes in Markdown.
4. On GitHub create a draft at `imleorathu/Muses` with tag `vX.Y.Z` matching
   the manifest. Attach **all** files in the new directory unchanged. Verify
   the release title and notes, then publish as the latest stable release.
   Do not reuse a version, replace an existing release or mark it prerelease.

## Trust and compatibility

The client uses the public GitHub latest-release endpoint. The release page
and asset URLs must belong to that repository and tag. Release text is
untrusted plain text, never installation instructions executed by the app.

`update-manifest.json` contains `packageName`, `version`, `releaseDate`,
`minimumSupportedVersionCode`, `critical`, and `assets`. Each asset carries
its own `versionCode`, `abi`, `supportedAbis`, `fileName`, byte `size` and
`sha256`. A universal asset only supports the ABIs actually present.
Names follow `Muses-vX.Y.Z-ABI.apk`. The release helper inspects Gradle
output metadata, APK badging, native libraries and signing certificates.

`update-manifest.json.sig` is the detached binary signature over the exact
manifest bytes. The local JDK signing helper uses the production keystore and
checks its public certificate fingerprint. Android verifies with the installed
certificate after checking the same pinned SHA-256 fingerprint. The algorithm
is SHA256withRSA or SHA256withECDSA according to the certificate key type.
`SHA256SUMS.txt` is for manual comparison. It is never a trust anchor.
Keep the private key and passwords outside version control and logs.

Without a signed compatible asset the app offers the release page.
`--critical` and `--minimum CODE` add signed advisory warnings. Neither blocks
the library. The user must explicitly start installation and approve Android's
installer. On Android 8 and later the user may have to allow this source first.

## Runtime

The Home banner and Settings > About > App Updates share Riverpod state.
Launch and resume checks use a six-hour interval. WorkManager schedules
network-connected checks approximately daily. Manual checks bypass the
interval. Notification permission is optional and requested from App Updates
when the user enables alerts. The app stores only updater preferences, release
cache and pending installation metadata in `muses_apk_updates`.
It streams to a private cache file and revalidates it before installation.
If the process dies, partial transfers are discarded on the next launch.
Verified files are reusable until Android evicts them or a new release replaces
them. Only an installed version and code matching the pending target count as
success. Android may stop playback when it replaces the application.

For isolated testing, the initial build can set `MUSES_UPDATE_STAGING=1` to
read `imleorathu/Muses-update-staging`. Use the production endpoint for the
final APK and ensure the next public release exceeds both test versions.
