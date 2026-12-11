# 调查报告：Flutter-OH 1.3.3 → 1.4.3 升级验证（2026-12-11）

## 结论

本仓 Flutter-OH SDK 从 `3.50.0+ohos-1.3.3` 升级到 `3.50.0+ohos-1.4.3`（Dart 3.14.0，上游 Flutter 3.50.1 补丁线）已完成本机适配，三端门禁全绿：

- `flutter analyze`：No issues found（14.3s）
- `flutter test`：1376 个测试全部通过（1m26s）
- Android debug APK 构建成功（77.7MB），真机安装、连接 bridge、收发消息验证通过
- 鸿蒙 debug HAP 构建成功（176.3MB），**无鸿蒙设备，未装机验证**
- `scripts/ci/docs-check.sh`：通过

## 版本事实

| 项 | 1.3.3（升级前） | 1.4.3（升级后） |
|---|---|---|
| SDK tag | `3.50.0+ohos-1.3.3` | `3.50.0+ohos-1.4.3` |
| Flutter | 3.50.0 | 3.50.0 |
| Dart | 3.13.0 | 3.14.0 |
| DevTools | 2.60.0 | 2.61.0 |
| 上游基线 | 3.50.0 | 3.50.1 |

1.4.3 相对 1.3.3 的同仓变更：`flutter_tools` 侧支持 Linux x64 定制 Dart SDK 与 Linux x64 AOT `gen_snapshot`（Release 直接提供 `dart-sdk-linux-x64-ohos.zip` 与 `dart-sdk-ohos-linux-x64.zip`）；`flutter_localizations` 依赖版本从 `>=0.1.0 <0.5.0` 收窄为 `>=0.1.0 <0.6.0`；`flutter_test` 要求 `test_api` 0.7.12。另含 `flutter/ohos` 分支合并上游 3.50.1 的修复（含 WebView 等，不涉及本仓）。

## 升级做了什么

### SDK 本地切换（`tools/flutter-oh`，不入库）

1. 旧环境备份到 `tools/backup-20261211-flutter-oh-1.3.3/`。
2. `git checkout 3.50.0+ohos-1.4.3`，删 `bin/cache` 重建。
3. 1.4.3 官方 Linux x64 Dart SDK 由较新工具链构建，UOS 20（glibc 2.28）上 `dart` 报 `GLIBC_2.43/2.38/2.29 not found`。本机把 `bin/internal/dart-sdk-url.ohos` 的 `dart-sdk-linux-x64.zip` 指回 CPF 兼容工件 `d55dc4bd…/dart-sdk-linux-x64.zip`，注释掉 `dart-sdk-ohos-linux-x64.zip` 行，手拷 `bin/cache/dart-sdk/bin/{dartaotruntime,snapshots/frontend_server_aot.dart.snapshot}` 到 `bin/cache/dart-sdk-ohos/`。
4. 手工补齐 artifact 缓存（国内镜像 `storage.flutter-io.cn` 下载 `linux-x64/artifacts.zip` 与 Android 工件极慢）：解压 `bin/cache/artifacts/engine/linux-x64/`、6 个 `android-*/linux-x64/`，写 `bin/cache/flutter_sdk_ohos.stamp` 与 `bin/cache/android-sdk.stamp`（值 `371f77202a73e8dff57a8b3bff75bca55c090aee`）。

### 仓库文件（已修改，未提交）

| 文件 | 改动 |
|---|---|
| `scripts/ci/setup-flutter-oh.sh` | TAG 默认改 1.4.3；删 CPF_BASE 清单重写逻辑，改为 1.4.3 原生流程；保留 clone 残留处理、宿主能力自检、HOS SDK stub、GITHUB_ENV/PATH |
| `.github/workflows/ci.yml` | 缓存 key 改 `flutter-oh-3.50.0+ohos-1.4.3-...`；注释更新 |
| `AGENTS.md` | §6/§10/§11 全部改 1.4.3；§11 旧 linux-x64 坑标注「1.3.x 历史，1.4.3 起已解决」并补老 glibc 回退说明 |
| `README.md` / `README.en.md` | 版本号改 1.4.3 |
| `docs/STRUCTURE.md` | Flutter-OH 版本改 1.4.3 |
| `docs/project/RELEASE.md` | 版本表改 1.4.3；排错表补 1.4.3 自带 AOT 运行时/glibc 回退 |
| `app/pubspec.lock` | `test_api 0.7.14 → 0.7.12`（1.4.3 的 flutter_test 约束） |

## 验证记录

- **analyze**：`No issues found! (ran in 14.3s)`。
- **test**：`flutter test` 1376 个用例全部通过（`All tests passed!`，1m26s）。
- **APK**：`flutter build apk --debug --target-platform android-arm64` → `app/build/app/outputs/flutter-apk/app-debug.apk`（77,718,546B）。仅一条 Kotlin 2.4.10「will soon be dropped，建议 ≥2.4.20」warning，不影响构建。
- **真机**：`UMX0220804025217`（JEF-AN20，1080×2400，HarmonyOS 兼容层）。`adb install -r` 成功（4.9s）→ 启动 `com.dsh.dshchat/.MainActivity` → 连接页点历史主机 `wangke-PC` → 会话列表/聊天页 → 输入 `reply with exactly: pong` → 收到 `pong`，WS 流式正常。
- **HAP**：`flutter build hap --debug --no-codesign` → `app/build/ohos/hap/entry-default-unsigned.hap`（176,339,329B，1m53s）。`hdc list targets` 为空，未装机。

## 遗留与待办

1. HAP 待鸿蒙设备（HUAWEI Mate X6，`3AX0225103005398`）接上后装机验证。
2. Kotlin 2.4.10 升级到 ≥2.4.20 的 warning 建议后续在 Android 壳侧跟进（非本次升级范围）。
3. 本次改动尚未 commit、未推送；推送需用户明确同意。
4. SDK 的 `dart-sdk-url.ohos` 本地补丁与手工 artifact 缓存为 UOS 20 环境特有，换机/重装需按 `AGENTS.md` §11 的 glibc 回退口径重做。

## 2026-12-11 补：Android 构建链版本线

Flutter 3.50 的 `DependencyVersionChecker` 会提示 Gradle 9.5.0 / AGP 9.3.1 / KGP 2.4.20 三条建议线
（error 线分别是 Gradle 9.3.1 / AGP 9.1.1 / 更低，不升级不会失败，但后续 SDK 会转 error）。

已升级：

- `app/android/gradle/wrapper/gradle-wrapper.properties`：Gradle 9.3.1 → **9.5.0**（腾讯镜像）
- `app/android/settings.gradle.kts`：AGP 9.1.1 → **9.3.1**，KGP 2.4.0 → **2.4.20**

验证：`flutter analyze` 无问题；`flutter test` 1376 全过；`flutter build apk --debug` 成功（75MB，
增量构建无任何 warning/deprecated 输出）；真机装机启动正常。

环境侧：本机 `tools/flutter-oh/packages/flutter_tools/gradle/settings.gradle.kts` 补了阿里云镜像
（mavenCentral / plugins.gradle.org 直连慢或 TLS 断），**不入库、CI 不受影响**，口径记在 `AGENTS.md` §11。
