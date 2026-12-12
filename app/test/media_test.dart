import 'package:dshchat/bridge/content.dart';
import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/ui/media_player.dart';
import 'package:flutter_test/flutter_test.dart';

/// 媒体块（桥 `media-blocks-v1`）与视频平台闸的纯函数测试。
void main() {
  group('ContentMediaRef', () {
    test('from/toJson 往返：type=media 四字段', () {
      final ref = ContentMediaRef.from({
        'type': 'media',
        'mediaType': 'video/mp4',
        'path': r'D:\out\frame1s.mp4',
        'name': 'frame1s.mp4',
      });
      expect(ref.mediaType, 'video/mp4');
      expect(ref.path, r'D:\out\frame1s.mp4');
      expect(ref.name, 'frame1s.mp4');
      expect(ref.toJson(), {
        'type': 'media',
        'mediaType': 'video/mp4',
        'path': r'D:\out\frame1s.mp4',
        'name': 'frame1s.mp4',
      });
    });

    test('缺 mediaType 按扩展名补；缺 name 从路径取', () {
      final ref = ContentMediaRef.from({
        'type': 'media',
        'path': 'D:/x/字幕最终版.wav',
      });
      expect(ref.mediaType, 'audio/wav');
      expect(ref.name, '字幕最终版.wav');
      expect(ref.isAudio, isTrue);
    });

    test('没有 path 的块无效（不上屏）', () {
      final ref = ContentMediaRef.from({'type': 'media', 'name': 'a.png'});
      expect(ref.isValid, isFalse);
    });

    test('分类：图片/视频/音频/未知文件', () {
      ContentMediaRef of(String mediaType) =>
          ContentMediaRef(mediaType: mediaType, path: '/a', name: 'a');
      expect(of('image/png').isImage, isTrue);
      expect(of('video/mp4').isVideo, isTrue);
      expect(of('audio/mpeg').isAudio, isTrue);
      expect(of('application/pdf').kindLabel, '文件');
      expect(of('video/mp4').kindLabel, '视频');
    });
  });

  group('ContentParts.parse', () {
    test('媒体块进 ContentParts.media，且不影响正文拼接', () {
      final parts = ContentParts.from([
        {'type': 'text', 'text': '帧已经抽好了：'},
        {'type': 'media', 'mediaType': 'image/png', 'path': 'D:/x/1.png'},
        {'type': 'media', 'mediaType': 'video/mp4', 'path': 'D:/x/1.mp4'},
      ]);
      expect(parts.text, '帧已经抽好了：');
      expect(parts.media.map((r) => r.name), ['1.png', '1.mp4']);
      expect(parts.images, isEmpty);
    });

    test('未知/缺路径的媒体块被丢掉，不崩', () {
      final parts = ContentParts.from([
        {'type': 'media', 'mediaType': 'image/png'},
        {'type': 'media', 'path': 'D:/x/a.unknownext'},
      ]);
      expect(parts.media.length, 1);
      expect(parts.media.single.mediaType, 'application/octet-stream');
    });
  });

  group('MIME 与路径工具', () {
    test('mediaTypeForName 大小写不敏感，未知扩展名走 octet-stream', () {
      expect(mediaTypeForName('A.MP4'), 'video/mp4');
      expect(mediaTypeForName('x.docx'), 'application/octet-stream');
      expect(mediaTypeForName('noext'), 'application/octet-stream');
    });

    test('baseNameOf 正反斜杠都认', () {
      expect(baseNameOf(r'D:\a\b\c.png'), 'c.png');
      expect(baseNameOf('/a/b/c.png'), 'c.png');
      expect(baseNameOf('c.png'), 'c.png');
    });

    test('normalizeMediaPath 统一正斜杠', () {
      expect(normalizeMediaPath(r'D:\a\b'), 'D:/a/b');
    });
  });

  group('mediaContentUri', () {
    test('中文/空格/rootId 都编码，不重复尾斜杠', () {
      final uri = mediaContentUri(
        'http://192.168.1.2:8080/',
        'D:',
        'D:/我的 图片/x.png',
      );
      expect(uri.path, '/api/v1/roots/D%3A/content');
      expect(uri.queryParameters['path'], 'D:/我的 图片/x.png');
    });
  });

  group('正文降级识别', () {
    test('正文里的视频/音频绝对路径被认出，最多 3 条且去重', () {
      const text = '已生成 /media/a/x.mp4 和 /media/a/x.mp4 还有 /media/a/y.wav，'
          '以及 /media/a/z.mp3，第四条 /media/a/w.m4a 不显示。';
      final refs = mediaRefsFromText(text);
      expect(refs.map((r) => r.path), [
        '/media/a/x.mp4',
        '/media/a/y.wav',
        '/media/a/z.mp3',
      ]);
      expect(refs.first.mediaType, 'video/mp4');
      expect(refs.last.name, 'z.mp3');
    });

    test('句末标点/反引号不粘进路径；图片与文档路径不收', () {
      const text = '看图 `/media/a/b.png`，文档 /media/a/c.md，视频 /media/a/d.mp4。';
      final refs = mediaRefsFromText(text);
      expect(refs.map((r) => r.path), ['/media/a/d.mp4']);
    });

    test('相对路径不认；空正文返回空表', () {
      expect(mediaRefsFromText('out/test.mp4 与 ./test.mp4'), isEmpty);
      expect(mediaRefsFromText(''), isEmpty);
    });
  });

  group('inlineVideoSupported', () {
    test('Android 与 iOS 开闸（2026-12-08 起 iOS 用 avfoundation 2.12.5）', () {
      expect(
        inlineVideoSupported('android', hasResolver: true),
        isTrue,
      );
      expect(inlineVideoSupported('ios', hasResolver: true), isTrue);
    });

    test('鸿蒙开闸（2026-12-09 起 CPF video_player_ohos 接手），桌面仍关', () {
      expect(inlineVideoSupported('ohos', hasResolver: true), isTrue);
      expect(inlineVideoSupported('linux', hasResolver: true), isFalse);
      expect(inlineVideoSupported('macos', hasResolver: true), isFalse);
    });

    test('没有解析器（未配对）时任何平台都不开', () {
      expect(
        inlineVideoSupported('android', hasResolver: false),
        isFalse,
      );
    });
  });
}

