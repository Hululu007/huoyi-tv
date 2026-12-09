import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/exe_plugin_repo.dart';
import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/plugin_market_screen.dart';
import 'package:moyi/widgets/exe_install_wizard.dart';

import 'fixtures.dart';

/// 插件市场第四区段「站点插件」接线验收（批 4）：进页拉共用
/// 仓索引（假拉取器）→ 已装包进行内标态 + 已装列表 → 点装走
/// 「下载验签 → 临时文件 → 安装向导」同一条链（向导用批 2+3
/// 的测试接缝，向导与真安装链由各自单测覆盖）→ 已装行卸载
/// 后仓库同版条目按已卸载记录隐藏。全程界面无「更新」字样。
///
/// 环境注记（与 site_picker_plugin_uninstall_test 同类）：单例
/// 装载器的账目读取要列目录，真文件 IO 在 widget 测试的
/// FakeAsync 区不完成——先在本文件第一个普通 test 里（真异步
/// 区）把账目读进单例缓存，组件测里 listInstalled 命中缓存
/// 即可完成；卸载的真实 IO 段照选站卸载测的 runAsync 点按法。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const chaoliuId = 'com.fanren.plugin.py.chaoliu';
  const testrepoId = 'com.fanren.plugin.py.testrepo';

  // 两条用例共用一个临时根：普通 test 预热的单例账目缓存与
  // 组件测的种子账目必须指向同一目录。
  final tempDir = Directory.systemTemp.createTempSync('exe_repo_screen_');
  tearDownAll(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  void mockPathProvider() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );
  }

  void seedChaoliuAccount() {
    final pluginDir = Directory(
      '${tempDir.path}/exe_plugins/$chaoliuId',
    )..createSync(recursive: true);
    File('${pluginDir.path}/installed.json').writeAsStringSync(
      jsonEncode({
        'pluginId': chaoliuId,
        'name': '🔞潮流AV',
        'version': '1.0.0',
        'packageSha256': 'seed',
        'stations': ['apk_chaoliu'],
        'jarSha256s': <String>[],
        'jarStations': <dynamic>[],
      }),
    );
  }

  test('预热：种子账目可被单例装载器读入缓存', () async {
    mockPathProvider();
    seedChaoliuAccount();
    ExePluginStations.instance.debugResetForTest();
    final accounts = await ExePluginStations.instance.listInstalled();
    expect(accounts.map((a) => a.pluginId), contains(chaoliuId));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  testWidgets('仓库区段：已装标态、点装走向导、卸载后同版条目隐藏', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    mockPathProvider();
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          ),
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = LocalStore(prefs);
    addTearDown(store.dispose);

    final fixtureBytes = File('test/fixtures/chaoliu.exe').readAsBytesSync();
    final fixtureSha = sha256.convert(fixtureBytes).toString();
    final testBytes = buildFxpPackageBytes(
      pluginId: testrepoId,
      name: '仓库测试包',
      version: '1.0.0',
      stations: [
        {
          'id': 'apk_testrepo',
          'kind': 'pyImport',
          'name': '仓库测试站',
          'zone': 'video',
          'file': 'testrepo.py',
          'contentType': 'video',
          'adult': false,
          'sort': 1,
          'homeUrl': '',
          'ext': '',
        },
      ],
      payloads: [
        (type: 'py', name: 'testrepo.py', bytes: utf8.encode('# fake\n')),
      ],
    );
    final testSha = sha256.convert(testBytes).toString();

    final wizardShas = <String>[];
    debugExeWizardBatchRunner = (files, {onProgress, cancelToken}) async {
      for (final file in files) {
        // 同步读：FakeAsync 区里 await 文件 IO 不返回（见文件头）。
        wizardShas.add(sha256.convert(file.readAsBytesSync()).toString());
        onProgress?.call(
          0,
          files.length,
          const ExeInstallProgress(phase: ExeInstallPhase.done),
        );
      }
      return [
        for (final file in files) ExeBatchItemResult(file: file, ok: true),
      ];
    };
    addTearDown(() => debugExeWizardBatchRunner = null);

    final indexJson = jsonEncode({
      'name': '凡人APK站点插件仓库',
      'plugins': [
        {
          'pluginId': chaoliuId,
          'name': '潮流AV',
          'version': '1.0.0',
          'url': 'packages/chaoliu.exe',
          'format': 'fxp1',
          'sha256': fixtureSha,
          'size': fixtureBytes.length,
          'stations': 1,
          'updatedAt': '2026-11-30',
        },
        {
          'pluginId': testrepoId,
          'name': '仓库测试包',
          'version': '1.0.0',
          'url': 'packages/testrepo.exe',
          'format': 'fxp1',
          'sha256': testSha,
          'size': testBytes.length,
          'stations': 1,
          'updatedAt': '2026-12-01',
        },
      ],
    });
    debugExePluginRepoFactory = () => ExePluginRepo(
      stations: ExePluginStations.instance,
      tempDirectoryProvider: () async => tempDir,
      indexFetcher: (uri) async => indexJson,
      packageFetcher: (uri) async {
        if (uri.path.endsWith('chaoliu.exe')) return fixtureBytes;
        if (uri.path.endsWith('testrepo.exe')) return testBytes;
        throw const FormatException('假仓库没有这个包');
      },
    );
    addTearDown(() => debugExePluginRepoFactory = null);

    // 页面滚动不用 scrollUntilVisible：页面里不止一个
    // Scrollable，且滚动途中目标行会重复构建，它的 .single 两
    // 头都撞。手写跳滚：挑视口最高的 Scrollable（页面本体），
    // 用它的 position 逐段往下跳，目标出现即停。
    Future<void> scrollPageUntilFound(Finder target) async {
      for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
        Element? best;
        var bestHeight = 0.0;
        for (final e in find.byType(Scrollable).evaluate()) {
          final ro = e.renderObject;
          if (ro is RenderBox && ro.size.height > bestHeight) {
            bestHeight = ro.size.height;
            best = e;
          }
        }
        if (best == null) break;
        final state = tester.state<ScrollableState>(find.byWidget(best.widget));
        final position = state.position;
        final next = (position.pixels + 500).clamp(
          0.0,
          position.maxScrollExtent,
        );
        if (next == position.pixels && target.evaluate().isEmpty) break;
        position.jumpTo(next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(target, findsWidgets);
    }

    Future<void> settle() async {
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tester.pumpWidget(
      MaterialApp(
        home: PluginMarketScreen(store: store, repository: FixtureRepository()),
      ),
    );
    await settle();

    // 滚到第四区段：标题、已装列表与账目行都在。
    await scrollPageUntilFound(find.text('站点插件'));
    await settle();
    expect(find.text('已装入的站点包'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('exe-repo-uninstall-$chaoliuId')),
      findsOneWidget,
    );
    // 仓库行：已装同版标「已装入」，未装的给安装钮。滚到测试包
    // 行（与潮流行相邻、同屏可见）；不按「潮流AV」滚——内置插件
    // 行同名会多匹配。
    await scrollPageUntilFound(find.text('仓库测试包'));
    await settle();
    expect(find.text('已装入'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('exe-repo-install-$testrepoId')),
      findsOneWidget,
    );
    // 全页无「更新」字样（D3：.exe 体系界面钉死）。
    expect(find.textContaining('更新'), findsNothing);

    // 点装测试包：下载验签 → 临时文件 → 向导（接缝回成功）。
    // 下载是真文件 IO，从 FakeAsync 区的点按发起会挂续体——照
    // 选站卸载测的法子在 runAsync 里点按，向导再靠 pump 推进。
    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const ValueKey('exe-repo-install-$testrepoId')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });
    await settle();
    expect(find.text('安装完成'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await settle();
    // 向导收到的正是仓库包字节（sha 与索引登记一致）。
    expect(wizardShas, [testSha]);

    // 卸载已装的潮流包：确认后已装列表消失、仓库同版条目隐藏。
    await scrollPageUntilFound(
      find.byKey(const ValueKey('exe-repo-uninstall-$chaoliuId')),
    );
    await tester.tap(find.byKey(const ValueKey('exe-repo-uninstall-$chaoliuId')));
    await settle();
    expect(find.text('卸载站点包'), findsOneWidget);
    // 卸载要做真实 IO：照选站卸载测的法子在 runAsync 里点按。
    await tester.runAsync(() async {
      await tester.tap(find.text('卸载'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });
    await settle();
    await settle();
    expect(find.text('已装入的站点包'), findsNothing);
    expect(find.text('潮流AV'), findsNothing); // 同版条目已隐藏
    expect(find.text('仓库测试包'), findsOneWidget); // 邻包不受影响
    final uninstalled = await ExePluginStations.instance.uninstalledVersions();
    expect(uninstalled[chaoliuId], '1.0.0');
    expect(tester.takeException(), isNull);
  });
}
