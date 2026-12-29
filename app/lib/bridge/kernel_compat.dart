/// 内核版本与桥版本的兼容判定（issue IL2EUA）。
///
/// 背景：桥 `2.29.0` 起把 `engines.dsh` 从 `>=0.2.2-rc.1 <0.3.0` 抬到
/// `>=0.3.0-rc.1 <0.4.0` —— 因为 DSH 0.3.0-rc.1 删掉了
/// `SessionController.modelCatalog()`，模型目录搬到 `modelController.catalog()`
/// （端点 `session/modelCatalog` → `models/catalog`）。桥侧结论是硬切：
/// **内核 0.2.x 必须留在桥 2.28.0**，没有双端点回落。
///
/// 于是「内核 0.2.x + 桥 2.29.0」是一个会静默坏掉的组合：设置页显示版本一致、
/// 看着一切正常，发消息却会失败（桥的 `attachments.ts` 在 prompt 热路径上直调
/// 已不存在的方法）。客户端手里已经有真值 —— `host` 帧的 `dshVersion`
/// （桥 `src/host/ws-host.ts`，解析不到时是空串，**不回落桥版本**）—— 所以这里
/// 只做纯客户端推导，不动协议、不加端点、不改帧。
///
/// 数据全部来自已有帧；老桥 `dshVersion` 为空时一律返回 false（不误报）。
library;

/// 桥第一次要求内核 >= 0.3.0-rc.1 的版本。
const String firstBridgeRequiringKernel03 = '2.29.0';

/// 内核 0.2.x 能用的最后一个桥版本（回退目标）。
const String lastBridgeForKernel02 = '2.28.0';

/// 桥 2.29.0 起要求的内核下界。
///
/// **必须小写 `rc`**：semver 的预发布标识区分大小写，`0.3.0-RC.1` 不等于
/// `0.3.0-rc.1`（桥仓 issue IL2ESG 里踩过一次，大写写法过不了 semver 比较）。
const String minKernelForBridge229 = '0.3.0-rc.1';

/// semver 子集比较（够用于 `major.minor.patch[-pre]` 这类版本串）。
///
/// 返回负数表示 [a] 小于 [b]，0 相等，正数大于。预发布按 semver 规范：
/// 有预发布的**小于**同号正式版；预发布之间逐段比，纯数字段按数值、其余按字典序，
/// 且数字段**小于**非数字段。
///
/// 为什么不复用 `bridgeVersionParts`（`release_check.dart` 的三段 `int` 比较）：
/// 它把段用 `int.tryParse` 读，`0.3.0-rc.1` 的第三段会被读成 0，于是
/// `0.3.0-rc.1` 被当成 `0.3.0` —— 恰好把「内核够不够新」判反。
int compareVersions(String a, String b) {
  final left = _parse(a);
  final right = _parse(b);
  for (var i = 0; i < 3; i++) {
    // `_parse` 已补齐三段，这里直接按下标取。
    final delta = left.core[i] - right.core[i];
    if (delta != 0) return delta < 0 ? -1 : 1;
  }
  if (left.pre.isEmpty && right.pre.isEmpty) return 0;
  if (left.pre.isEmpty) return 1; // 正式版 > 同号预发布
  if (right.pre.isEmpty) return -1;
  final n = left.pre.length > right.pre.length ? left.pre.length : right.pre.length;
  for (var i = 0; i < n; i++) {
    if (i >= left.pre.length) return -1;
    if (i >= right.pre.length) return 1;
    final l = left.pre[i];
    final r = right.pre[i];
    final ln = int.tryParse(l);
    final rn = int.tryParse(r);
    final lNum = ln != null && ln.toString() == l;
    final rNum = rn != null && rn.toString() == r;
    if (lNum && rNum) {
      if (ln != rn) return ln < rn ? -1 : 1;
    } else if (lNum != rNum) {
      return lNum ? -1 : 1; // 数字段 < 非数字段
    } else if (l != r) {
      return l.compareTo(r) < 0 ? -1 : 1;
    }
  }
  return 0;
}

/// 当前这台主机是不是「内核太旧、桥太新」的组合。
///
/// 命中条件三条同时成立：[kernel] 非空、[bridge] >= [firstBridgeRequiringKernel03]、
/// [kernel] < [minKernelForBridge229]。任一版本读不到就返回 false ——
/// 宁可少提示，也不要在版本未知时吓人（老桥的 `dshVersion` 就是空串）。
bool kernelTooOldForBridge({
  required String kernel,
  required String bridge,
}) {
  if (kernel.trim().isEmpty || bridge.trim().isEmpty) return false;
  if (compareVersions(bridge, firstBridgeRequiringKernel03) < 0) return false;
  return compareVersions(kernel, minKernelForBridge229) < 0;
}

/// 桥 4.5.0 之前把 `engines.dsh` 钉死在 `<0.4.0`，内核 0.4.0 起会被内核预检拒绝加载。
/// 命中这个组合时客户端应提示「升级桥或回退内核」，与旧内核提示方向相反。
const String firstBridgeSupportingKernel04 = '4.5.2';
const String minKernelForBridge452 = '0.4.0-rc.1';

bool kernelTooNewForBridge({
  required String kernel,
  required String bridge,
}) {
  if (kernel.trim().isEmpty || bridge.trim().isEmpty) return false;
  if (compareVersions(kernel, minKernelForBridge452) < 0) return false;
  return compareVersions(bridge, firstBridgeSupportingKernel04) < 0;
}

class _Parsed {
  _Parsed(this.core, this.pre);

  final List<int> core;
  final List<String> pre;
}

_Parsed _parse(String version) {
  // 构建元数据（`+3`）与空白不参与比较；`2.19.0+3` 与 `2.19.0` 等价。
  final core = version.split('+').first.trim();
  final dash = core.indexOf('-');
  final numberPart = dash < 0 ? core : core.substring(0, dash);
  final prePart = dash < 0 ? '' : core.substring(dash + 1);
  final numbers = [
    for (final p in numberPart.split('.')) int.tryParse(p) ?? 0,
  ];
  // 补齐三段：`3` / `x.y.z` 这类串也要能参与比较，调用方按下标取值不做长度判断。
  while (numbers.length < 3) {
    numbers.add(0);
  }
  return _Parsed(
    numbers,
    prePart.isEmpty ? const <String>[] : prePart.split('.'),
  );
}
