/**
 * 选本地文件（系统文档选择器）→ 字节复制进应用缓存目录。
 *
 * 对齐安卓/iOS DshPlatform.pickFile（契约 A：手机本地文件发送）：
 * 返回 {path,name,size}（size 为十进制字节字符串），取消回 null，
 * 失败 error 带中文文案。差异说明：
 * - Dart 侧 `File(picked['path']).readAsBytes()` 读不了 picker 给的
 *   `file://docs/...` URI，必须先复制到应用沙盒 cacheDir；
 * - 用 @kit.CoreFileKit 的 picker（即 @ohos.file.picker）DocumentViewPicker.select
 *   拿文件 uri，再用 fileIo 的 fd 复制，整份字节不进内存。
 */

import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { Dlog } from './Dlog';

/** 选文件结果（error 非空即失败）。 */
export class PickedFile {
  path: string = '';
  name: string = '';
  size: string = '';
  error: string = '';
}

/** 拉起系统文档选择器选一个文件；用户取消返回 null。 */
export async function pickFile(context: common.UIAbilityContext): Promise<PickedFile | null> {
  const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
  const uris: Array<string> = await viewPicker.select(options);
  if (uris === undefined || uris === null || uris.length === 0) {
    return null;
  }
  return cachePickedFile(context, uris[0]);
}

/** 读选择器 uri → fd 复制进 cacheDir → 回 {path,name,size}。 */
async function cachePickedFile(context: common.UIAbilityContext, uri: string): Promise<PickedFile> {
  const out: PickedFile = new PickedFile();
  let srcFile: fs.File | null = null;
  let destFile: fs.File | null = null;
  try {
    srcFile = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const stat: fs.Stat = await fs.stat(srcFile.fd);
    const name: string = nameOfUri(uri);
    const dest: string = context.cacheDir + '/picked-' + Date.now().toString() + '-' + name;
    destFile = await fs.open(
      dest,
      fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC
    );
    // fd→fd 复制：整份字节不经 ArkTS 内存，几十 MB 的文件也不会撑爆堆。
    await fs.copyFile(srcFile.fd, destFile.fd);
    out.path = dest;
    out.name = name;
    out.size = stat.size.toString();
  } catch (e) {
    Dlog.warn('cachePickedFile failed: ' + JSON.stringify(e));
    if (out.error.length === 0) {
      out.error = '文件读取失败';
    }
  } finally {
    if (destFile !== null) {
      try {
        fs.closeSync(destFile.fd);
      } catch (e) {
        // 关闭失败不再抛出。
      }
    }
    if (srcFile !== null) {
      try {
        fs.closeSync(srcFile.fd);
      } catch (e) {
        // 同上。
      }
    }
  }
  return out;
}

/** 从选择器 uri 取文件名；FileUri 取不到时回退末段，再兜底 'file'。 */
function nameOfUri(uri: string): string {
  try {
    const file: fileUri.FileUri = new fileUri.FileUri(uri);
    if (file.name.length > 0) {
      return safeNameOf(file.name);
    }
  } catch (e) {
    Dlog.warn('nameOfUri failed: ' + JSON.stringify(e));
  }
  const parts: string[] = uri.split('/');
  const tail: string = parts.length > 0 ? parts[parts.length - 1] : '';
  let decoded: string = tail;
  try {
    decoded = decodeURIComponent(tail);
  } catch (e) {
    // 非法转义保留原串。
  }
  return decoded.length > 0 ? safeNameOf(decoded) : 'file';
}

/** 文件名去路径分隔符（拼进 cacheDir 绝对路径前用）。 */
function safeNameOf(name: string): string {
  const base: string = name.split('/').join('_').split('\\').join('_');
  return base.length === 0 ? 'file' : base;
}
