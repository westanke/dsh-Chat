/// 粘贴附件与发送路径（`part of composer.dart`）。
///
/// 2026-12-08 从 composer.dart 拆出守宪法 §7 单文件 ≤500 行：
/// 粘贴转附件（`composer_paste.dart` 的纯函数）+ 三态发送键 + `_send`。
/// part 文件共享库作用域，`_pendingImages` 等私有成员照常可用。

part of 'composer.dart';

/// 8MiB 遗留拦截：只在不走 image-binary-v1 时生效。
///
/// 内联 base64 把原图放大 4/3，8MiB 后约 11.2MB，已贴着桥 12MB 的 content 上限；
/// 二进制通道把字节放进二进制帧（上限 512MB），不需要这道限制。
bool shouldRejectLargeImageByLegacyLimit(int bytes, {required bool binaryImages}) =>
    !binaryImages && bytes > 8 * 1024 * 1024;

extension _ComposerAttachments on ComposerState {
  /// controller 变化监听：识别「一次插入超阈值的长文本」并把它转成附件。
  ///
  /// 监听 controller 而不是输入框 onChanged：粘贴是 `TextEditingValue`
  /// 整体替换，onChanged 也收得到，但语音转写、命令补全等程序性写入走的是
  /// controller —— 统一在这里守一道，阈值内的短插入原样放行。
  void _watchPaste() {
    final text = _controller.text;
    if (_absorbingPaste) {
      _lastText = text;
      return;
    }
    final ins = insertedPaste(_lastText, text);
    _lastText = text;
    if (ins == null || !shouldPasteAsFile(ins.text)) return;
    if (_pendingAttachments.length >= ComposerState._maxAttachments) {
      _toast(L10n.tr('composer.s64', {'count': ComposerState._maxAttachments}));
      return;
    }
    final bytes = utf8.encode(ins.text);
    if (bytes.length > ComposerState._maxAttachmentBytes) {
      _toast(L10n.tr('composer.s65'));
      return;
    }
    final attachment = TextAttachment(
      name: pastedFileName(DateTime.now()),
      bytes: bytes,
    );
    final next = text.replaceRange(ins.at, ins.at + ins.text.length, '');
    _absorbingPaste = true;
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: ins.at),
    );
    _lastText = next;
    _absorbingPaste = false;
    _refresh(() => _pendingAttachments.add(attachment));
    _toast(
      '${L10n.tr('composer.s66', {'name': attachment.name})}（${attachmentSizeLabel(bytes.length)}）',
    );
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text, style: DsTypography.small)));
  }

  /// 发送键三态（对照 companion ComposerSendPolicy.resolve）。
  ///
  /// 老桥没有 turn-cancel-v1（或帧表没声明 session-cancel）时「停止」不出现：
  /// 否则点了也不会应答，界面一直卡在生成中。
  _SendKeyState get _sendKeyState {
    if (_hasText || _hasImage || _pendingAttachments.isNotEmpty) {
      return _SendKeyState.send;
    }
    if (widget.streaming) {
      final gw = widget.gateway;
      if (gw == null || CapabilityGate.enabled(gw, DsCapabilities.turnCancel)) {
        return _SendKeyState.stop;
      }
      return _SendKeyState.disabled;
    }
    return _SendKeyState.disabled;
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty && _pendingImages.isEmpty && _pendingAttachments.isEmpty) {
      return;
    }
    // 斜杠命令优先（真机反馈 2026-11-04 第 3 项）：`/xxx args` 不进聊天。
    if (_trySendCommand()) return;
    final imgs = List<_PendingImage>.of(_pendingImages);
    final files = List<TextAttachment>.of(_pendingAttachments);
    if (imgs.isEmpty && files.isEmpty) {
      widget.onSend(text);
    } else if (files.isEmpty) {
      // 8MiB 是内联 base64 的遗留口径（base64 后约 11.2MB，贴着桥 12MB content 上限）。
      // 桥支持 image-binary-v1 时图片走二进制帧（上限 512MB），不受此限；只有老桥
      // 或宿主不支持二进制、会回落内联时才保留这道拦截（与 chat_state.send 同判据）。
      final binaryImages = widget.gateway?.imageBinaryEnabled ?? false;
      for (final img in imgs) {
        if (shouldRejectLargeImageByLegacyLimit(
          File(img.path).lengthSync(),
          binaryImages: binaryImages,
        )) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(L10n.tr('composer.s67', {'name': img.name})),
            ),
          );
          return;
        }
      }
      widget.onSendWithImages(text, [
        for (final img in imgs)
          PromptPart.image(img.mediaType, img.base64, name: img.name),
      ]);
    } else {
      widget.onSendWithAttachments?.call(text, [
        for (final img in imgs)
          PromptPart.image(img.mediaType, img.base64, name: img.name),
      ], files);
    }
    _refresh(() {
      _controller.clear();
      _pendingImages.clear();
      _pendingAttachments.clear();
      // 发送成功即清草稿（chat-demo clearSentDraft 口径；命令分支不清编辑器，
      // 草稿也随之保留，草稿始终与编辑器内容一致）。
      composerDrafts.clearSentDraft(widget.sessionId);
    });
  }
}
