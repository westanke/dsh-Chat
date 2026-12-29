/// 注入上下文来源（DSH `user/message` 事件的 `data.source`，`kind != 'user'`）。
///
/// DSH 会把 runtime-context / skill-catalog / time-context 等注入内容也记成
/// `user/message`（`data.source.kind` 区分）。桌面端 WebUI 把它显示为可折叠的
/// 「上下文」注入行（`ContextInjectionRow`：折叠态一行摘要，点开看正文）；
/// 手机端原先整条丢弃，用户完全看不到模型实际收到哪些上下文。
/// 2026-12-29 需求：全部显示为折叠块，默认折叠。
library;

/// 一条 `user/message` 的来源（仅注入上下文会构造它；真实用户消息为 null）。
class ContextSource {
  const ContextSource({required this.kind, this.form});

  /// 来源种类：`runtime-context` / `skill-catalog` / `time-context` / …
  final String kind;

  /// 形态：`snapshot` / `catalog` / `notice` / `instructions` / `relay` / `recall`。
  final String? form;
}

/// 从 `user/message` 的 `data.source` 判断是否注入上下文。
///
/// 返回 null = 真实用户消息（source 缺省 / 非 Map / kind 缺省 / kind=='user'）；
/// 返回 [ContextSource] = 注入上下文（kind 是非空字符串且不等于 `'user'`）。
/// 畸形 kind（非字符串、空串）由调用方按原逻辑继续丢弃。
ContextSource? contextSourceOf(Object? source) {
  if (source is! Map) return null;
  final kind = source['kind'];
  if (kind is! String || kind.isEmpty || kind == 'user') return null;
  final form = source['form'];
  return ContextSource(
    kind: kind,
    form: form is String && form.isNotEmpty ? form : null,
  );
}
