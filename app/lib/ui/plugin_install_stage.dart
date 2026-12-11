/// 插件安装/更新流程的阶段（`plugin_install_sheet` 与 `plugin_update_sheet` 共用）。
library;

/// 安装流程的阶段。
enum InstallStage {
  /// 还没开始，等用户填 spec。
  editing,

  /// 正在调 `inspect` 解析包名/地址（会出网）。
  inspecting,

  /// 预检被内核拒绝（已装、找不到、不是 bundle…）。
  refused,

  /// 正在等 `installBundle` 的回执。
  submitting,

  /// 已受理，正在轮询进度。
  running,

  /// 成功。
  done,

  /// 失败。
  failed,
}
