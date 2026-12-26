# FlClash (Android Fork)

Android-only форк [FlClash](https://github.com/chen08209/FlClash) на базе **`v0.9.7`** (ядро Rust **Concord**), с усиленной приватностью Android VPN-режима, профильным split tunneling и собственным каналом обновлений `makriq-org/FlClash`.

## Отличия от апстрима

- **Standalone Android-сборка:** `applicationId = "com.makriq.flclash"`, обновления берутся из релизов `makriq-org/FlClash` через встроенный Android self-updater из `v0.9.7`.
- **VPN hardening (Android):** в VPN-режиме принудительно закрываются локальные inbound-порты (`mixed-port`, `socks-port`, `port`, `redir-port`, `tproxy-port`), отключаются `allow-lan`, `external-controller`, `systemProxy` и `allowBypass`; собственные HTTP-запросы приложения идут в обход локального прокси.
- **Снижение фингерпринтинга туннеля:** нейтральное имя сессии `VPN` и случайные IPv4/IPv6 tunnel-адреса при каждом запуске (если пользователь не задал свои).
- **Profile-driven split tunneling:** поддержка `tun.include-package`, `tun.exclude-package`, `include/exclude-package-file` и `include/exclude-package-url` (inline, файлы внутри `profiles/`, кэшируемые HTTP(S)-списки, glob `*`, regex `re:`/`regex:`/`regexp:`, исключения `!`).
- **Android-only CI:** сборка, подпись, тесты и публикация релизов настроены только для Android (`.github/workflows/build.yaml` и `.github/workflows/android-branch-build.yml`).

[Правила для приложений](docs/android-profile-split-tunneling.md) задаются в профиле. Если для них нужен доступ к списку приложений, FlClash запросит его при запуске VPN.

## Локальная разработка (Nix)

```bash
nix develop
flutter pub get
dart format --output=none --set-exit-if-changed lib/common/android_split_tunneling.dart lib/common/android_vpn_hardening.dart test/common/android_vpn_hardening_test.dart test/common/android_split_tunneling_test.dart
flutter analyze --no-fatal-infos
flutter test test/common/android_vpn_hardening_test.dart test/common/android_split_tunneling_test.dart
```

## Подготовка и выпуск релиза

1. Подготовить файл заметок `docs/releases/<tag>.md` (например, `docs/releases/v1.0.0-pre.1.md`).
2. Убедиться, что зелёный прогон `android-branch-build` и проверен APK на реальном Android-устройстве.
3. Создать и отправить тег `v1.0.0-pre.1` (или `v1.0.0`) — workflow `.github/workflows/build.yaml` соберёт подписанные split APK, посчитает `.sha256` и опубликует релиз.

## Лицензия

GPL-3.0 — см. [LICENSE](LICENSE).
