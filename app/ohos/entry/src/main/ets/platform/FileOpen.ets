/**
 * 文件打开 —— 系统文件预览（Preview Kit）+ 隐式 want 查看器。
 *
 * 鸿蒙的 startAbility(viewData) 靠 Want.type 匹配目标应用声明的 UTD 类型；
 * 直接把 MIME（甚至 roots/resolve 回的 application/octet-stream）塞进去，
 * 系统匹配不到真正的办公软件，只会弹出一堆无关应用的「选择打开方式」。
 * 因此这里：
 * 1. Office/PDF 先用系统 Preview Kit 打开（系统自带 Excel/Word/PPT 预览，
 *    预览页右上角还能「使用其他应用打开」跳到移动办公等编辑器）；
 * 2. 预览不可用时，按扩展名给出精准 UTD 类型再 startAbility，
 *    让「选择打开方式」只列出真正支持该格式的应用。
 */
import { common, wantConstant, Want } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { filePreview } from '@kit.PreviewKit';
import { Dlog } from './Dlog';

/** 取文件名最后一段扩展名（小写，不含点）。 */
function extOf(path: string): string {
  const dot: number = path.lastIndexOf('.');
  if (dot < 0 || dot >= path.length - 1) {
    return '';
  }
  return path.substring(dot + 1).toLowerCase();
}

/** Preview Kit 支持的办公文档扩展名 → mimeType（其余返回空串）。 */
export function previewMimeOf(ext: string): string {
  switch (ext) {
    case 'xlsx':
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    case 'xls':
      return 'application/vnd.ms-excel';
    case 'csv':
      return 'text/csv';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    case 'doc':
      return 'application/msword';
    case 'pptx':
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    case 'ppt':
      return 'application/vnd.ms-powerpoint';
    case 'pdf':
      return 'application/pdf';
    case 'ofd':
      return 'general.ofd';
    default:
      return '';
  }
}

/**
 * 扩展名 → HarmonyOS UTD 类型；未收录返回空串。
 * 覆盖 artifactKindOf 的全部格式（UTD 预置列表 / FileManagerService 图标格式表）。
 */
export function utTypeByExt(ext: string): string {
  switch (ext) {
    // 表格
    case 'xlsx':
      return 'org.openxmlformats.spreadsheetml.sheet';
    case 'xlsm':
      return 'org.openxmlformats.spreadsheetml.sheet.macroenabled';
    case 'xltx':
      return 'org.openxmlformats.spreadsheetml.template';
    case 'xls':
      return 'com.microsoft.excel.xls';
    case 'xlt':
      return 'com.microsoft.excel.xlt';
    case 'csv':
      return 'general.comma-separated-values-text';
    case 'ods':
      return 'org.oasis.opendocument.spreadsheet';
    case 'ofd':
      return 'general.ofd';
    // 文档 / PDF
    case 'docx':
      return 'org.openxmlformats.wordprocessingml.document';
    case 'docm':
      return 'org.openxmlformats.wordprocessingml.document.macroenabled';
    case 'doc':
      return 'com.microsoft.word.doc';
    case 'dotx':
      return 'org.openxmlformats.wordprocessingml.template';
    case 'odt':
      return 'org.oasis.opendocument.text';
    case 'rtf':
      return 'general.rich-text';
    case 'wps':
      return 'com.kingsoft.office.writer.wps';
    // 演示
    case 'pptx':
      return 'org.openxmlformats.presentationml.presentation';
    case 'pptm':
      return 'org.openxmlformats.presentationml.presentation.macroenabled';
    case 'ppsx':
      return 'org.openxmlformats.presentationml.slideshow';
    case 'ppt':
      return 'com.microsoft.powerpoint.ppt';
    case 'odp':
      return 'org.oasis.opendocument.presentation';
    case 'key':
      return 'com.apple.iwork.keynote.key';
    case 'pdf':
      return 'com.adobe.pdf';
    // 图片
    case 'png':
      return 'general.png';
    case 'jpg':
    case 'jpeg':
    case 'jpe':
      return 'general.jpeg';
    case 'gif':
      return 'general.gif';
    case 'webp':
      return 'general.webp';
    case 'bmp':
      return 'com.microsoft.bmp';
    case 'svg':
      return 'general.svg-image';
    case 'heic':
      return 'general.heic';
    case 'tif':
    case 'tiff':
      return 'general.tiff';
    case 'avif':
      return 'org.aomedia.avif-image';
    // 音频（inlineVideoEnabled=false 或桌面端兜底）
    case 'mp3':
      return 'general.mp3';
    case 'wav':
      return 'com.microsoft.waveform-audio';
    case 'm4a':
      return 'general.mpeg-4-audio';
    case 'flac':
      return 'general.flac';
    case 'ogg':
      return 'general.ogg';
    case 'aac':
      return 'general.aac';
    // 压缩包
    case 'zip':
      return 'general.zip-archive';
    case 'tar':
      return 'general.tar-archive';
    case 'gz':
      return 'org.gnu.gnu-zip-archive';
    case 'tgz':
      return 'org.gnu.gnu-zip-tar-archive';
    case '7z':
      return 'org.7-zip.7-zip-archive';
    case 'rar':
      return 'com.rarlab.rar-archive';
    case 'xz':
      return 'general.archive';
    // 文本 / 网页 / 代码
    case 'md':
    case 'markdown':
      return 'general.markdown';
    case 'txt':
      return 'general.plain-text';
    case 'html':
    case 'htm':
      return 'general.html';
    case 'xml':
      return 'general.xml';
    case 'log':
      return 'general.log';
    case 'json':
    case 'yaml':
    case 'yml':
    case 'toml':
      return 'general.plain-text';
    case 'dart':
      return 'general.source-code';
    case 'ts':
      return 'general.type-script';
    case 'js':
      return 'general.java-script';
    case 'py':
      return 'general.python-script';
    case 'sh':
      return 'general.shell-script';
    // 音视频（video_player 未启用时的兜底）
    case 'mp4':
      return 'general.mpeg-4';
    case 'm4v':
      return 'com.apple.m4v';
    case 'mov':
      return 'com.apple.quicktime-movie';
    case 'mkv':
      return 'org.matroska.mkv';
    case 'webm':
      return 'org.webmproject.webm';
    case 'avi':
      return 'general.avi';
    case 'mpg':
    case 'mpeg':
      return 'general.mpeg';
    case '3gp':
      return 'general.3gpp';
    default:
      return '';
  }
}

/** 扩展名优先 → UTD；未收录时退回 MIME（octet-stream 归 general.file）。 */
export function utTypeOf(mime: string, path: string): string {
  const ext: string = extOf(path);
  const byExt: string = utTypeByExt(ext);
  if (byExt.length > 0) {
    return byExt;
  }
  // 识别不了时宁可给 general.file，也不要把 application/octet-stream
  // 交给隐式匹配去猜（UTD API 对未知后缀会生成动态ID，目标应用不会声明）。
  if (mime.length > 0 && mime !== 'application/octet-stream') {
    return mime;
  }
  return 'general.file';
}

/** 字节落沙箱后交系统预览/查看器，返回是否成功调起。 */
export async function openFileBytes(
  ctx: common.UIAbilityContext,
  name: string,
  bytes: Uint8Array,
  mime: string
): Promise<boolean> {
  if (name.length === 0 || bytes.byteLength === 0) {
    return false;
  }
  // Uint8Array 可能带 offset，复制成独立 ArrayBuffer 再写。
  const ab: ArrayBuffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(ab).set(bytes);
  const safeName: string = name.split('/').join('_').split('\\').join('_');
  const dest: string = ctx.filesDir + '/open-' + Date.now().toString() + '-' + safeName;
  const file: fs.File = await fs.open(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    await fs.write(file.fd, ab);
  } finally {
    fs.closeSync(file.fd);
  }
  const uri: string = fileUri.getUriFromPath(dest);
  const ext: string = extOf(dest);
  const previewMime: string = previewMimeOf(ext);
  if (previewMime.length > 0) {
    try {
      const can: boolean = await filePreview.canPreview(ctx, uri);
      if (can) {
        const info: filePreview.PreviewInfo = {
          title: name,
          uri: uri,
          mimeType: previewMime
        };
        await filePreview.openPreview(ctx, info);
        Dlog.warn('openFile preview ok: ' + ext + ' mime=' + mime);
        return true;
      }
    } catch (e) {
      Dlog.warn('filePreview failed: ' + JSON.stringify(e));
    }
  }
  return await startViewer(ctx, dest, uri, mime);
}

/** 隐式 want 拉起文件应用：官方 want 形态优先，再按 entity / URI 形式兜底。 */
async function startViewer(
  ctx: common.UIAbilityContext,
  dest: string,
  uri: string,
  mime: string
): Promise<boolean> {
  const type: string = utTypeOf(mime, dest);
  // 官方文件打开示例不带 entities；部分查看器声明 entity.system.default，
  // entity.system.home 只作为最后兜底（它属于桌面入口，不能优先匹配）。
  const entityCandidates: Array<Array<string>> = [
    [],
    ['entity.system.default'],
    ['entity.system.home']
  ];
  // 带 authority 的 fileUri 优先；部分查看器 skill 写 host=""，再试纯 file://。
  const uris: Array<string> = [uri, 'file://' + dest];
  Dlog.warn('openFile try mime=' + mime + ' type=' + type + ' dest=' + dest);
  for (let i = 0; i < entityCandidates.length; i++) {
    for (let u = 0; u < uris.length; u++) {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: entityCandidates[i],
        uri: uris[u],
        type: type,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION |
          wantConstant.Flags.FLAG_AUTH_WRITE_URI_PERMISSION
      };
      try {
        await ctx.startAbility(want);
        return true;
      } catch (e) {
        Dlog.warn('startAbility viewData failed: ' + JSON.stringify(e));
      }
    }
  }
  return false;
}
