/**
 * 文件分享与保存 —— 安卓 `PlatformMedia.kt` 的鸿蒙对应物。
 *
 * 三条链路（与 Dart 侧 `DshPlatform` 的 saveFile/saveUrl/shareUrl 对齐）：
 * - saveFile：内存字节 → 系统保存对话框（DocumentViewPicker.save）；
 * - saveUrl：带鉴权头流式下载到 cacheDir → 保存对话框；
 * - shareUrl：下载到 cacheDir → ShareKit 系统分享面板（文件 URI）。
 * - shareFile：内存字节写 cacheDir → ShareKit。
 *
 * 鸿蒙没有「下载到公共目录」的免交互 API：写用户可见位置必须过
 * DocumentViewPicker（用户选目录），所以「保存」在鸿蒙上是一次选位置交互；
 * 分享走 ShareKit，无需选位置。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { request } from '@kit.BasicServicesKit';
import { Dlog } from './Dlog';
import { utTypeByExt } from './FileOpen';

/** 文件名去路径分隔符（保存/分享都用它）。 */
function safeNameOf(name: string): string {
  const base: string = name.split('/').join('_').split('\\').join('_');
  return base.length === 0 ? 'file' : base;
}

/** 扩展名 → UT 类型；认不出时退回 MIME 映射，再退回 general.file。 */
function utdOf(name: string, mime: string): string {
  const dot: number = name.lastIndexOf('.');
  if (dot >= 0 && dot < name.length - 1) {
    const ext: string = name.substring(dot + 1).toLowerCase();
    const byExt: string = utTypeByExt(ext);
    if (byExt.length > 0) {
      return byExt;
    }
    try {
      // UTD API 要求带点号（'.xlsx'）；未预置后缀会生成 flex.* 动态类型，
      // 目标应用不会声明它，不能交给 ShareKit 做精确匹配。
      const byUtd: string = utd.getUniformDataTypeByFilenameExtension('.' + ext);
      if (byUtd.length > 0 && !byUtd.startsWith('flex.') && !byUtd.startsWith('dynamic.')) {
        return byUtd;
      }
    } catch (e) {
      Dlog.warn('utd by ext failed: ' + JSON.stringify(e));
    }
  }
  switch (mime) {
    case 'video/mp4':
    case 'video/m4v':
      return 'general.mpeg-4';
    case 'video/quicktime':
      return 'com.apple.quicktime-movie';
    case 'video/webm':
      return 'org.webmproject.webm';
    case 'audio/mpeg':
      return 'general.mpeg';
    case 'audio/mp4':
    case 'audio/x-m4a':
      return 'general.mpeg-4';
    case 'text/markdown':
      return 'general.plain-text';
    case 'text/plain':
      return 'general.plain-text';
    default:
      return 'general.file';
  }
}

/** 把 Uint8Array 复制成独立 ArrayBuffer（通道传来的可能带 offset）。 */
function bufferOf(bytes: Uint8Array): ArrayBuffer {
  const ab: ArrayBuffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(ab).set(bytes);
  return ab;
}

/** 下载远程文件到 cacheDir（带鉴权头），返回沙箱路径。 */
export async function downloadToCache(
  ctx: common.UIAbilityContext,
  url: string,
  headers: Record<string, string>,
  name: string
): Promise<string> {
  const dest: string = ctx.cacheDir + '/dl-' + Date.now().toString() + '-' + safeNameOf(name);
  const config: request.DownloadConfig = {
    url: url,
    header: headers,
    filePath: dest
  };
  const task: request.DownloadTask = await request.downloadFile(ctx, config);
  return await new Promise<string>((resolve: (value: string) => void, reject: (e: Error) => void) => {
    task.on('complete', () => {
      resolve(dest);
    });
    task.on('fail', (err: number) => {
      reject(new Error('download failed: ' + err.toString()));
    });
  });
}

/** 系统保存对话框：把沙箱里的 [srcPath] 另存到用户选的位置。 */
export async function saveFileToPicker(
  ctx: common.UIAbilityContext,
  srcPath: string,
  name: string
): Promise<boolean> {
  const options: picker.DocumentSaveOptions = {
    newFileNames: [safeNameOf(name)]
  };
  const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
  const uris: Array<string> = await viewPicker.save(options);
  if (uris === undefined || uris === null || uris.length === 0) {
    return false;
  }
  const destFile: fs.File = await fs.open(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    await fs.copyFile(srcPath, destFile.fd);
  } finally {
    fs.closeSync(destFile.fd);
  }
  return true;
}

/** 系统保存对话框：把内存字节写到用户选的位置。 */
export async function saveBytesToPicker(
  ctx: common.UIAbilityContext,
  bytes: Uint8Array,
  name: string
): Promise<boolean> {
  const options: picker.DocumentSaveOptions = {
    newFileNames: [safeNameOf(name)]
  };
  const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
  const uris: Array<string> = await viewPicker.save(options);
  if (uris === undefined || uris === null || uris.length === 0) {
    return false;
  }
  const destFile: fs.File = await fs.open(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    await fs.write(destFile.fd, bufferOf(bytes));
  } finally {
    fs.closeSync(destFile.fd);
  }
  return true;
}

/** ShareKit 系统分享面板：分享沙箱里的文件。 */
export async function shareFileViaShareKit(
  ctx: common.UIAbilityContext,
  path: string,
  name: string,
  mime: string
): Promise<boolean> {
  try {
    const record: systemShare.SharedRecord = {
      utd: utdOf(name, mime),
      uri: fileUri.getUriFromPath(path),
      title: name
    };
    const data: systemShare.SharedData = new systemShare.SharedData(record);
    const controller: systemShare.ShareController = new systemShare.ShareController(data);
    const options: systemShare.ShareControllerOptions = {
      selectionMode: systemShare.SelectionMode.SINGLE,
      previewMode: systemShare.SharePreviewMode.DEFAULT
    };
    await controller.show(ctx, options);
    return true;
  } catch (e) {
    Dlog.warn('shareFileViaShareKit failed: ' + JSON.stringify(e));
    return false;
  }
}

/** 内存字节写 cacheDir 后分享。 */
export async function shareBytes(
  ctx: common.UIAbilityContext,
  bytes: Uint8Array,
  name: string,
  mime: string
): Promise<boolean> {
  const dest: string = ctx.cacheDir + '/share-' + Date.now().toString() + '-' + safeNameOf(name);
  const file: fs.File = await fs.open(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    await fs.write(file.fd, bufferOf(bytes));
  } finally {
    fs.closeSync(file.fd);
  }
  return await shareFileViaShareKit(ctx, dest, name, mime);
}
