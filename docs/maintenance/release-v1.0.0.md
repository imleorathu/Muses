# Android v1.0.0 release readiness

Date: 2026-12-14. This records release preparation, not a claim that the
application passed all tests or that an official release was published.

## Signing and identity

The owner authorized creation of the first production signing key after local
recovery found only an Android debug key. The production key and its recovery
configuration are stored outside the repository with restricted permissions.
The ignored Android signing configuration references that key. No signing
password or private key belongs in a source commit or release asset.

- Application ID: `com.musesapp.muses`.
- Label: `Muses`.
- Version name/code: `1.0.0` / `1`.
- Minimum Android API: 24; target/compile API: 37.
- Native architectures: `arm64-v8a`, `armeabi-v7a`.
- Alias: `muses-production`.
- Certificate SHA-256:
  `DD:EB:E5:31:C2:93:FB:4A:84:A0:FA:14:23:CB:7D:66:0D:14:C0:1F:F4:44:92:09:90:DC:EC:25:5E:68:97:48`.

Release tasks no longer fall back to debug signing. Task-graph checks reject
missing/incomplete configuration, a missing keystore, incorrect passwords, an
invalid alias and Android debug certificates before application tasks execute.
Each rejection was exercised with Gradle dry-runs; a debug dry-run succeeded.
Temporary negative-test signing configurations were removed before creating the
production configuration.

## Build repairs

The previous pinned FFmpeg AC-4 source revision returned HTTP 404. The build now
pins the maintained FFmpeg 6.0.1 branch at
`0019ba9f7ff80afffda0d5a043bd2af580b779a7`, with SHA-256 archive verification.
Its source attribution was updated. Build directories are isolated by revision
to avoid reusing configure symlinks, generated headers or object files from a
different source tree. Both native architectures compiled.

Gradle initially selected an editor runtime without `jlink`. A complete local
JDK 25 was selected through local process configuration, without adding machine
paths to project files. Python 3.11 was installed locally for Chaquopy bytecode
compilation; unrelated Homebrew dependency upgrades were avoided.

The owner authorized omitting the optional Discord Social SDK for this release.
The build uses `MUSES_DISCORD_SDK=0`; Discord presence is unavailable. The source
bridge remains registered. Liquid Glass and application functionality were not
redesigned during release preparation.

## Checks actually run

| Check | Result |
| --- | --- |
| Pinned Flutter 3.50.1 | Verified |
| Dependency resolution | Passed |
| Flutter semantics SDK patch | Verified |
| Localization generation | Passed |
| Dart formatting, `lib/` | 1,071 files checked; no changes |
| Flutter analysis | Passed, no issues |
| Focused caption, glass, artwork, status-bar and underlay tests | 91 passed |
| Python YouTube audio-selection tests | 8 passed |
| SQLite album paging, focused reruns | Both tests passed across reruns |
| Broad Flutter suite | 8,950 passed, 208 failed, 11 skipped (stale desktop/iOS/legacy UI expectations) |
| SQLite album paging, focused rerun | Passed (2/2) |
| APK signature and identity | Verified (`Muses-v1.0.0.apk`, 198 MiB, V2+V3, `muses-production`) |
| APK Rust/native payload audit | Passed (`arm64-v8a`, `armeabi-v7a`) |
| AAB signature, package/version and bundle structure | Verified (`Muses-v1.0.0.aab`, 189 MiB, JAR signed, `muses-production`) |
| Staged-source secret scan | No findings |
| Shell syntax and Git whitespace checks | Passed |

The broad suite stopped making progress and was interrupted. It did not pass.
Failures include stale desktop presentation expectations, Android accessibility
target sizing, setup recovery expectations and library normalization/paging.
These have not all been established as harmless or repaired. The focused pass
does not substitute for the broader failures.

Two paging failures were subsequently traced to fixtures expecting separate
local/downloaded album entries. Current browsing deliberately combines matching
album keys. The fixture now retains 1,000 distinct combined albums, verifies
four tracks per album after mirror deduplication, and updates both copies of an
album's display name for the refresh check. Both tests passed in focused runs;
application queries were unchanged. The broad suite was not rerun after this
fixture correction, and its other failures remain unresolved.

The connected physical phone has a debug-signed installation. Its certificate
differs from the new production certificate. No production APK was installed,
no uninstall was attempted and no application data was cleared. Production
launch, playback, radio, podcast imports, captions, notifications, background
playback and rendering have not been verified on that device.

## Publication gate

An official production-ready release remains blocked by unresolved broad-suite
failures and missing production-device validation. Signed artifacts can be
reviewed locally, but a successful build alone does not establish readiness.
Do not describe unverified features or performance as successfully tested.

The existing local checkpoint is preserved. Pre-existing application source and
tests are retained. The six pre-existing, untracked device/performance reports
remain local rather than being included in this release preparation commit.
