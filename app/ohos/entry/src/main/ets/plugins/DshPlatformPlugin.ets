/**
 * 平台能力插件 —— Flutter MethodChannel `dsh/platform`。
 *
 * 对齐安卓 MainActivity.kt 的 dsh/platform（:116）：
 *   speak / stopSpeak / share / pickImage / appVersion /
 *   downloadApk / downloadStatus / installApk / openFile / shareFile
 *
 * 鸿蒙口径：
 * - speak/stopSpeak → CoreSpeechKit（platform/Tts.ets）；
 * - share → ShareKit（platform/Share.ets）；
 * - pickImage → 系统相册 picker，读字节嗅探后复制进 cacheDir（platform/PhotoPick.ets）；
 * - pickFile → 系统文档 picker（DocumentViewPicker.select），fd 复制进 cacheDir，
 *   回 {path,name,size}（platform/FilePick.ets，契约 A）；
 * - appVersion → bundleManager 读 versionName/versionCode（由 Flutter 工具链从 pubspec 注入）；
 * - downloadApk/downloadStatus/installApk → 鸿蒙是应用市场分发制，不能自更新，
 *   返回失败占位（Dart 侧 supportsInAppUpdate=false 不会走到这里）；
 * - openFile → 字节写 cacheDir 后 startAbility(ohos.want.action.viewData)。
 * - shareFile/saveFile/saveUrl/shareUrl → 系统分享面板（ShareKit）与保存对话框（DocumentViewPicker），
 *   见 platform/FileTransfer.ets。
 *
 * UI 上下文来自 AbilityAware：configureFlutterEngine 阶段引擎已 attachToAbility，
 * add() 会立即回调 onAttachedToAbility。
 */

import { common, wantConstant, Want } from '@kit.AbilityKit';
import { bundleManager } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import {
  AbilityAware,
  AbilityPluginBinding,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import { pickImage, pickImages, PickedPhoto } from '../platform/PhotoPick';
import { pickFile, PickedFile } from '../platform/FilePick';
import {
  downloadToCache,
  saveBytesToPicker,
  saveFileToPicker,
  shareBytes,
  shareFileViaShareKit
} from '../platform/FileTransfer';
import { shareText } from '../platform/Share';
import { speak, stopSpeak } from '../platform/Tts';
import { Dlog } from '../platform/Dlog';

export default class DshPlatformPlugin implements FlutterPlugin, AbilityAware {
  private channel: MethodChannel | null = null;
  private uiContext: common.UIAbilityContext | null = null;

  getUniqueClassName(): string {
    return 'DshPlatformPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'dsh/platform');
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.handle(call, result);
      }
    });
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.uiContext = null;
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.uiContext = binding.getAbility().context as common.UIAbilityContext;
  }

  onDetachedFromAbility(): void {
    this.uiContext = null;
  }

  /** 通道方法分派（每个分支恰好回一次 result）。 */
  private handle(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'appVersion':
        this.reportAppVersion(result);
        break;
      case 'speak':
        speak(call.args as string)
          .then((ok: boolean) => {
            result.success(ok);
          })
          .catch((e: Object) => {
            Dlog.warn('speak failed: ' + JSON.stringify(e));
            result.success(false);
          });
        break;
      case 'stopSpeak':
        stopSpeak();
        result.success(null);
        break;
      case 'share':
        this.handleShare(call.args as string, result);
        break;
      case 'openUrl':
        this.handleOpenUrl(call.args as string, result);
        break;
      case 'pickImage':
        this.handlePickImage(result);
        break;
      case 'pickImages':
        this.handlePickImages(call, result);
        break;
      case 'pickFile':
        this.handlePickFile(result);
        break;
      case 'downloadApk':
        // 鸿蒙不允许应用自更新（应用市场审核制）。
        result.success(-1);
        break;
      case 'downloadStatus':
        result.success(null);
        break;
      case 'installApk':
        result.success(false);
        break;
      case 'openFile':
        this.handleOpenFile(call, result);
        break;
      case 'shareFile':
        this.handleShareFile(call, result);
        break;
      case 'saveFile':
        this.handleSaveFile(call, result);
        break;
      case 'saveUrl':
        this.handleSaveUrl(call, result);
        break;
      case 'shareUrl':
        this.handleShareUrl(call, result);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  /** 本机安装版本 "versionName+versionCode" 的两个字段。 */
  private reportAppVersion(result: MethodResult): void {
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      const map: Map<string, Object> = new Map<string, Object>();
      map.set('version', info.versionName);
      map.set('code', info.versionCode);
      result.success(map);
    } catch (e) {
      Dlog.warn('appVersion failed: ' + JSON.stringify(e));
      result.success(null);
    }
  }

  private handleOpenUrl(url: string, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null || url === null || url.length === 0) {
      result.success(false);
      return;
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url
    };
    ctx.startAbility(want)
      .then(() => {
        result.success(true);
      })
      .catch((e: Object) => {
        Dlog.warn('openUrl failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  private handleShare(text: string, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    shareText(ctx, text)
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('share failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  private handlePickImage(result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(null);
      return;
    }
    pickImage(ctx)
      .then((photo: PickedPhoto | null) => {
        result.success(pickedMapOf(photo));
      })
      .catch((e: Object) => {
        Dlog.warn('pickImage failed: ' + JSON.stringify(e));
        const map: Map<string, Object> = new Map<string, Object>();
        map.set('error', '图片读取失败');
        result.success(map);
      });
  }

  /** 本地文件选择（契约 A）：系统文档 picker → cacheDir → {path,name,size}。 */
  private handlePickFile(result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(null);
      return;
    }
    pickFile(ctx)
      .then((file: PickedFile | null) => {
        result.success(pickedFileMapOf(file));
      })
      .catch((e: Object) => {
        Dlog.warn('pickFile failed: ' + JSON.stringify(e));
        const map: Map<string, Object> = new Map<string, Object>();
        map.set('error', '文件读取失败');
        result.success(map);
      });
  }

  private handlePickImages(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(null);
      return;
    }
    let limit: number = 6;
    const args = call.args as Map<Object, Object>;
    const rawLimit = args.get('limit');
    if (rawLimit !== undefined && rawLimit !== null) {
      const n: number = rawLimit as number;
      if (n >= 1) {
        limit = n;
      }
    }
    pickImages(ctx, limit)
      .then((photos: PickedPhoto[] | null) => {
        if (photos === null) {
          result.success(null);
          return;
        }
        const list: Array<Map<string, Object>> = [];
        for (const photo of photos) {
          const one: Map<string, Object> | null = pickedMapOf(photo);
          if (one !== null) {
            list.push(one);
          }
        }
        result.success(list);
      })
      .catch((e: Object) => {
        Dlog.warn('pickImages failed: ' + JSON.stringify(e));
        result.success(null);
      });
  }

  /**
   * MIME → HarmonyOS UT 类型。
   *
   * 系统播放器（`com.huawei.hmos.videoplayer`）在 want 里声明的是 UT 类型
   * （`general.mpeg-4` 等），不认 `video/mp4`：直接拿 MIME 去 startAbility
   * 只会落到浏览器的「选择打开方式」，视频 App 一个都不出现。没映射的
   * 类型原样回传，不猜。
   */
  private utTypeOf(mime: string, path: string): string {
    // 桥的 `roots/resolve` 对 .mp4 有时回 `application/octet-stream`（没有
    // 扩展名表），只信 MIME 会永远匹配不到视频 App；扩展名能认的全按 UT 走。
    const ext: string = path.substring(path.lastIndexOf('.') + 1).toLowerCase();
    const byExt = this.utTypeByExt(ext);
    if (byExt.length > 0) {
      return byExt;
    }
    switch (mime) {
      case 'video/mp4':
      case 'video/m4v':
        return 'general.mpeg-4';
      case 'video/x-m4v':
        return 'com.apple.m4v';
      case 'video/quicktime':
        return 'com.apple.quicktime-movie';
      case 'video/x-matroska':
      case 'video/mkv':
        return 'org.matroska.mkv';
      case 'video/webm':
        return 'org.webmproject.webm';
      case 'video/x-msvideo':
        return 'general.avi';
      case 'video/mpeg':
        return 'general.mpeg';
      case 'video/3gpp':
        return 'general.3gpp';
      default:
        return mime;
    }
  }

  private utTypeByExt(ext: string): string {
    switch (ext) {
      case 'mp4':
      case 'm4v':
        return 'general.mpeg-4';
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

  /** 内存字节 → 系统分享面板（md 等小文件）。 */
  private handleShareFile(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    const args = call.args as Map<Object, Object>;
    const name: string = args.get('name') as string;
    const rawBytes = args.get('bytes');
    if (!(rawBytes instanceof Uint8Array) || name === undefined || name.length === 0) {
      result.success(false);
      return;
    }
    shareBytes(ctx, rawBytes as Uint8Array, name, this.mimeOf(args))
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('shareFile failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  /** 内存字节 → 系统保存对话框（md 等小文件）。 */
  private handleSaveFile(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    const args = call.args as Map<Object, Object>;
    const name: string = args.get('name') as string;
    const rawBytes = args.get('bytes');
    if (!(rawBytes instanceof Uint8Array) || name === undefined || name.length === 0) {
      result.success(false);
      return;
    }
    saveBytesToPicker(ctx, rawBytes as Uint8Array, name)
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('saveFile failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  /** 远程文件 → 保存对话框（先下到 cacheDir）。 */
  private handleSaveUrl(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    const args = call.args as Map<Object, Object>;
    const name: string = args.get('name') as string;
    const url: string = args.get('url') as string;
    if (name === undefined || url === undefined || name.length === 0 || url.length === 0) {
      result.success(false);
      return;
    }
    downloadToCache(ctx, url, headersOf(args), name)
      .then((path: string) => saveFileToPicker(ctx, path, name))
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('saveUrl failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  /** 远程文件 → 系统分享面板（先下到 cacheDir）。 */
  private handleShareUrl(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    const args = call.args as Map<Object, Object>;
    const name: string = args.get('name') as string;
    const url: string = args.get('url') as string;
    if (name === undefined || url === undefined || name.length === 0 || url.length === 0) {
      result.success(false);
      return;
    }
    downloadToCache(ctx, url, headersOf(args), name)
      .then((path: string) => shareFileViaShareKit(ctx, path, name, this.mimeOf(args)))
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('shareUrl failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  private mimeOf(args: Map<Object, Object>): string {
    const rawMime = args.get('mime');
    if (rawMime !== undefined && rawMime !== null && (rawMime as string).length > 0) {
      return rawMime as string;
    }
    return 'application/octet-stream';
  }

  /** 文件字节落 cacheDir → startAbility 交系统查看器。 */
  private handleOpenFile(call: MethodCall, result: MethodResult): void {
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    const args = call.args as Map<Object, Object>;
    const name: string = args.get('name') as string;
    const rawMime = args.get('mime');
    const mime: string =
      rawMime !== undefined && rawMime !== null && (rawMime as string).length > 0
        ? (rawMime as string)
        : 'application/octet-stream';
    const rawBytes = args.get('bytes');
    if (!(rawBytes instanceof Uint8Array) || name.length === 0) {
      result.success(false);
      return;
    }
    const bytes: Uint8Array = rawBytes as Uint8Array;
    // 复制成独立 ArrayBuffer（Uint8Array 可能带 offset，不能直接拿 .buffer 写）。
    const ab: ArrayBuffer = new ArrayBuffer(bytes.byteLength);
    new Uint8Array(ab).set(bytes);
    const safeName: string = name.split('/').join('_').split('\\').join('_');
    const dest: string = ctx.cacheDir + '/open-' + Date.now().toString() + '-' + safeName;
    this.writeAndOpen(ctx, dest, ab, mime, result);
  }

  private writeAndOpen(
    ctx: common.UIAbilityContext,
    dest: string,
    ab: ArrayBuffer,
    mime: string,
    result: MethodResult
  ): void {

    const self = this;
    fs.open(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC)
      .then((file: fs.File) => {
        return fs.write(file.fd, ab).then(() => {
          fs.closeSync(file.fd);
          return self.startViewer(ctx, dest, mime);
        });
      })
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('openFile failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  private async startViewer(
    ctx: common.UIAbilityContext,
    dest: string,
    mime: string
  ): Promise<boolean> {
    // 不同查看器的 skill 声明的 entity 不一样：华为视频播放器只声明
    // `entity.system.home`，常见查看器声明 `entity.system.default`。
    // 隐式 want 的 entity 必须命中目标 skill，所以按「home → default → 不带」
    // 依次试，谁第一个匹配上就用谁；全失败才回 false（Dart 侧提示）。
    const entityCandidates: Array<Array<string>> = [
      ['entity.system.home'],
      ['entity.system.default'],
      []
    ];
    // `fileUri.getUriFromPath` 带 authority（file://<bundle>/…），隐式匹配时
    // 有些查看器的 skill 写的是 host=""，对不上；纯 `file:///…` 更通用。
    // 两种都试，先不带 authority。
    const uris: Array<string> = [
      fileUri.getUriFromPath(dest),
      'file://' + dest
    ];
    Dlog.warn('openFile try mime=' + mime + ' type=' + this.utTypeOf(mime, dest) + ' dest=' + dest);
    for (let u = 0; u < uris.length; u++) {
      for (let i = 0; i < entityCandidates.length; i++) {
        const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: entityCandidates[i],
        uri: uris[u],
        type: this.utTypeOf(mime, dest),
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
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
}

/** 通道 Map 的 headers → 下载请求头 Record。 */
function headersOf(args: Map<Object, Object>): Record<string, string> {
  const out: Record<string, string> = {};
  const raw = args.get('headers');
  if (raw instanceof Map) {
    const map = raw as Map<Object, Object>;
    map.forEach((value: Object, key: Object) => {
      out[key.toString()] = value.toString();
    });
  }
  return out;
}

/** PickedPhoto → Dart 侧约定的 Map；取消回 null。 */
function pickedMapOf(photo: PickedPhoto | null): Map<string, Object> | null {
  if (photo === null) {
    return null;
  }
  const map: Map<string, Object> = new Map<string, Object>();
  if (photo.error.length > 0) {
    map.set('error', photo.error);
    return map;
  }
  map.set('path', photo.path);
  map.set('name', photo.name);
  map.set('mediaType', photo.mediaType);
  return map;
}

/** PickedFile → Dart 侧约定的 Map；取消回 null。 */
function pickedFileMapOf(file: PickedFile | null): Map<string, Object> | null {
  if (file === null) {
    return null;
  }
  const map: Map<string, Object> = new Map<string, Object>();
  if (file.error.length > 0) {
    map.set('error', file.error);
    return map;
  }
  map.set('path', file.path);
  map.set('name', file.name);
  map.set('size', file.size);
  return map;
}
