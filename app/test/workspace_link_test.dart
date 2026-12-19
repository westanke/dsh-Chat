// 消息内「工作区文件链接」的判定与解析（ui/workspace_link.dart）。
import 'package:dshchat/ui/workspace_link.dart';
import 'package:dshchat/ui/md_viewer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('workspacePathOf', () {
    test('http/https 不归本模块', () {
      expect(workspacePathOf('https://example.com/a.md'), isNull);
      expect(workspacePathOf('http://x/y.txt'), isNull);
    });

    test('绝对路径直接用', () {
      expect(
        workspacePathOf('/media/wangke/OFFICE/workspace/README.md'),
        '/media/wangke/OFFICE/workspace/README.md',
      );
    });

    test('file:// 去掉 scheme', () {
      expect(workspacePathOf('file:///tmp/a.md'), '/tmp/a.md');
    });

    test('相对路径要拼 cwd，且必须命中可读扩展名', () {
      expect(
        workspacePathOf('docs/README.md', cwd: '/w'),
        '/w/docs/README.md',
      );
      // 不在白名单里的扩展名不当文件
      expect(workspacePathOf('docs/a.unknownext', cwd: '/w'), isNull);
      // 没有 cwd 就不猜
      expect(workspacePathOf('docs/README.md'), isNull);
    });

    test('行尾标点剥掉', () {
      expect(workspacePathOf('/w/a.md.'), '/w/a.md');
      expect(workspacePathOf('/w/a.md)'), '/w/a.md');
    });

    test('空串与纯文字不算', () {
      expect(workspacePathOf('   '), isNull);
      expect(workspacePathOf('看看这个'), isNull);
    });

    group('位置后缀剥掉（2026-12-19 鸿蒙真机：代码引用点开报「文件不在授权目录内」）', () {
      test('绝对路径 + GitHub 行号锚点', () {
        expect(workspacePathOf('/w/src/iroh.tsx#L26'), '/w/src/iroh.tsx');
        expect(workspacePathOf('/w/README.md#L235-L237'), '/w/README.md');
        expect(workspacePathOf('/w/lib.rs#L197-L203'), '/w/lib.rs');
      });

      test('相对路径 + 行号锚点（拼 cwd，且 .tsx/.rs 已入白名单）', () {
        expect(
          workspacePathOf('src/iroh.tsx#L26', cwd: '/w'),
          '/w/src/iroh.tsx',
        );
        expect(workspacePathOf('lib.rs#L197-L203', cwd: '/w'), '/w/lib.rs');
      });

      test('编译器风格 :行 / :行:列 / 行范围', () {
        expect(workspacePathOf('/w/a.ts:12'), '/w/a.ts');
        expect(workspacePathOf('/w/a.ts:12-34'), '/w/a.ts');
        expect(workspacePathOf('/w/a.ts:12:5'), '/w/a.ts');
      });

      test('#L 大小写不敏感，行范围第二段可不带 L', () {
        expect(workspacePathOf('/w/a.md#l7'), '/w/a.md');
        expect(workspacePathOf('/w/a.md#L12-34'), '/w/a.md');
      });

      test('行尾标点在外层时先剥标点再剥位置', () {
        expect(workspacePathOf('/w/a.md#L26).'), '/w/a.md');
      });

      test('网页锚点与端口不误剥（scheme 分支先行返回 null）', () {
        expect(workspacePathOf('https://e.com/a#L1'), isNull);
        expect(workspacePathOf('http://host:8080/a.md'), isNull);
      });
    });

    group('Windows 绝对路径（2026-12-02 真机）', () {
      test('盘符 + 反斜杠：原样认绝对，不再拼 cwd', () {
        expect(
          workspacePathOf(
            r'D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png',
            cwd: r'D:\ai\proj',
          ),
          'D:/Programs/Toonflow-app/data/.tmp/h3test/out/cmp3.png',
        );
      });

      test('盘符 + 正斜杠', () {
        expect(
          workspacePathOf('D:/x/docs/a.md', cwd: '/w'),
          'D:/x/docs/a.md',
        );
      });

      test('UNC 路径', () {
        expect(
          workspacePathOf(r'\\server\share\docs\a.md'),
          '//server/share/docs/a.md',
        );
      });

      test('没有扩展名的 Windows 绝对路径仍当文件', () {
        expect(workspacePathOf(r'D:\x\docs\a.unknownext'), 'D:/x/docs/a.unknownext');
      });
    });
  });

  group('locationOf：位置后缀起始行（跳到指定行用）', () {
    test('#L 锚点行号与行范围', () {
      expect(locationOf('/w/iroh.tsx#L26'), (start: 26, end: null));
      expect(locationOf('/w/README.md#L235-L237'), (start: 235, end: 237));
      expect(locationOf('/w/a.md#L12-34'), (start: 12, end: 34));
      expect(locationOf('/w/a.md#l7'), (start: 7, end: null));
    });

    test('编译器风格 :行 / :行-行 / :行:列', () {
      expect(locationOf('/w/a.ts:12'), (start: 12, end: null));
      expect(locationOf('/w/a.ts:12-34'), (start: 12, end: 34));
      // 行:列的两个数字是「12 行 5 列」，列不当结束行。
      expect(locationOf('/w/a.ts:12:5'), (start: 12, end: null));
    });

    test('相对路径与行尾标点同样能解析', () {
      expect(locationOf('src/iroh.tsx#L26'), (start: 26, end: null));
      expect(locationOf('/w/a.md#L26).'), (start: 26, end: null));
    });

    test('没有位置后缀 / 网页锚点 / 端口 → null', () {
      expect(locationOf('/w/a.md'), isNull);
      expect(locationOf('https://e.com/a#L1'), isNull);
      expect(locationOf('http://host:8080/a.md'), isNull);
    });
  });

  group('sourceScrollOffsetForLine：源码视图跳行定位', () {
    const h = 22.0;
    test('第 1 行停在顶部', () {
      expect(sourceScrollOffsetForLine(1, 100, h, 2000), 0.0);
    });

    test('第 26 行 = (26-1) * 行高', () {
      expect(sourceScrollOffsetForLine(26, 100, h, 2000), 25 * h);
    });

    test('行号超出文件行数时夹到最后一行', () {
      expect(sourceScrollOffsetForLine(999, 100, h, 5000), 99 * h);
    });

    test('可滚范围不足时夹到 maxExtent', () {
      expect(sourceScrollOffsetForLine(50, 100, h, 300), 300.0);
    });

    test('文件比一屏短（maxExtent=0）时停在顶部', () {
      expect(sourceScrollOffsetForLine(10, 5, h, 0), 0.0);
    });
  });
}
