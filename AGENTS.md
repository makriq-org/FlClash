# AGENTS.md

Android-only fork of [FlClash](https://github.com/chen08209/FlClash) (`makriq-org/FlClash`), rebased cleanly on upstream `v0.9.7` with the Rust `concord` core.

## Key Identity & Versioning

- **Repository / updates:** `repository = 'makriq-org/FlClash'` in [lib/common/constant.dart](lib/common/constant.dart).
- **Android `applicationId`:** `com.makriq.flclash` in [android/app/build.gradle.kts](android/app/build.gradle.kts).
- **Kotlin package & MethodChannels:** intentionally kept as `com.follow.clash` (`namespace`, `Components.PACKAGE_NAME`, `constant.dart`'s `packageName`) so upstream syncs stay minimal and JNI/channel names match.
- **Release line:** `1.0.0` (`version: 1.0.0+2026122401` in [pubspec.yaml](pubspec.yaml); prerelease suffixes like `-pre.1` live in the git tag `v1.0.0-pre.1`, matching upstream `tool/package.dart`).
- **Submodules:** [.gitmodules](.gitmodules) uses HTTPS URLs for `concord` and `plugins/prism_ui` so CI can check them out without SSH keys.

## Fork-Specific Behavior

1. **Android VPN hardening** ([lib/common/android_vpn_hardening.dart](lib/common/android_vpn_hardening.dart)):
   - In Android VPN mode, forces `port`, `socks-port`, `mixed-port`, `redir-port`, `tproxy-port` to `0`, `allow-lan: false`, `external-controller: close`, `secret: ''`, and clears `dns.listen` / `dns.listen-routing-mark`.
   - Forces `VpnOptions.allowBypass = false`, `systemProxy = false`, `bypassDomain = []`, `port = 0`.
   - Stops routing the app's own HTTP requests through `localhost:$mixedPort` ([lib/providers/http.dart](lib/providers/http.dart)).
   - Wired in [lib/providers/state/system.dart](lib/providers/state/system.dart) (`updateParams`, `sharedState`, `vpnOptions`) and [lib/providers/actions/setup_apply.dart](lib/providers/actions/setup_apply.dart).
2. **Android VPN tunnel identity** ([android/service/src/main/java/com/follow/clash/service/VpnService.kt](android/service/src/main/java/com/follow/clash/service/VpnService.kt)):
   - Sets generic VPN session name `"VPN"`.
   - Randomizes IPv4 (`172.16.0.0/12`, `/30`) and IPv6 (`fd00::/8`, `/126`) tunnel endpoints per start when user overrides (`inet4Address`/`inet6Address`) are blank.
   - `TunAddresses.kt` stays untouched so upstream `TunAddressesTest` continues to pass.
3. **Profile-driven split tunneling** ([lib/common/android_split_tunneling.dart](lib/common/android_split_tunneling.dart)):
   - Reads raw `tun.include-package`, `tun.exclude-package`, `*-package-file`, `*-package-url` directly from the profile YAML.
   - Supports glob (`*`), regex (`re:`, `regex:`, `regexp:`), negation (`!`), local files constrained to `profilesPath`, and cached remote HTTP(S) lists.
   - Resolves into `AccessControlProps` inside `vpnOptionsProvider` ([lib/providers/state/system.dart](lib/providers/state/system.dart)).
4. **Built-in self-update:** uses upstream `v0.9.7` (`lib/common/app_update.dart`, `AppDownloadManager.kt`, `AppPackageInstaller.kt`) pointing at `makriq-org/FlClash`.

## Development & CI

- **Local devShell:** `nix develop` (defined in [flake.nix](flake.nix)) provides Flutter 3.50.3, Rust, Go, JDK 17, Python 3, `yq`, `jq`.
- **Unit tests for fork modules:**
  - `test/common/android_vpn_hardening_test.dart`
  - `test/common/android_split_tunneling_test.dart`
- **CI workflows (Android-only):**
  - [.github/workflows/android-branch-build.yml](.github/workflows/android-branch-build.yml) — checks, Android unit tests, signed APK artifacts on `migrate/**`, `release/**`, `feature/**`, `fix/**`, or manual dispatch.
  - [.github/workflows/build.yaml](.github/workflows/build.yaml) — release pipeline on tag push `v*` with `validate_release_notes.py`, signing secrets (`KEYSTORE`, `KEY_ALIAS`, `STORE_PASSWORD`, `KEY_PASSWORD`), SHA-256 checksums, and GitHub Release publishing.
- **Release notes:** stored in `docs/releases/<tag>.md` and validated by `.github/scripts/validate_release_notes.py`.

## Rules

- Do not re-add desktop build jobs to release workflows; this fork ships Android APKs only.
- Do not change `packageName` in `lib/common/constant.dart` or `Components.PACKAGE_NAME` unless renaming all Kotlin packages and JNI symbols together.
- Do not publish a release or push a `v*` tag without explicit user confirmation.
