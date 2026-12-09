import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/bottom_nav_config.dart';
import 'package:moyi/exe_plugin_stations.dart';
import 'package:moyi/home_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';

import 'fixtures.dart';

/// 批 5 显隐收口钉测（D2 转译案 + 对差 C4 红线）：
/// ① .exe 托管站（py 行认装载器账目、jar 行认 jar:apk: 前缀 +
///    importExt）进选站弹窗插件区，不漏进导入区/内置区；
/// ② 没有 .exe 站时插件区计数 0、只出空态文案、不出任何站行
///    （_sourcePickerGroups 对空区不产组）；
/// ③ 底栏显隐是用户自管（bottomNavOrderV1/bottomNavHiddenV1）：
///    .exe 整轮安装+卸载后两键逐字不变（C4：插件状态不许覆盖
///    用户自管底栏）。
/// ④ 听读/小说/漫画区零改动由批 1 的 zone 拒收 + 既有分区测
///    覆盖，本文件只钉片库选站弹窗与底栏两面。
///
/// 环境注记同 exe_plugin_repo_screen_test：单例账目缓存先在本
/// 文件第一个普通 test 里（真异步区）预热；HomeScreen 泵法照
/// site_picker_plugin_uninstall_test（手动 pump、不泵全应用）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const chaoliuId = 'com.fanren.plugin.py.chaoliu';
  final tempDir = Directory.systemTemp.createTempSync('exe_zone_vis_');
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

  test('预热账目缓存 + 底栏用户自管不被 .exe 安装/卸载覆盖（C4）', () async {
    mockPathProvider();
    // 种子账目 → 单例缓存（组件测 isManagedSiteId 同步读缓存）。
    final pluginDir = Directory('${tempDir.path}/exe_plugins/$chaoliuId')
      ..createSync(recursive: true);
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
    ExePluginStations.instance.debugResetForTest();
    final accounts = await ExePluginStations.instance.listInstalled();
    expect(accounts.map((a) => a.pluginId), contains(chaoliuId));
    expect(ExePluginStations.instance.isManagedSiteId('apk_chaoliu'), isTrue);
    expect(ExePluginStations.instance.isManagedSiteId('missav'), isFalse);

    // C4：用户自管底栏（改过顺序、藏了一个页签）落盘后，跑一轮
    // .exe 安装+卸载，两键必须逐字不变。
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final layout = BottomNavLayout.fromStored(
      BottomNavTab.values.map((t) => t.id).join(','),
      BottomNavTab.values.last.id,
    );
    await layout.save(prefs);
    final orderBefore = prefs.getString(BottomNavLayout.orderKey);
    final hiddenBefore = prefs.getString(BottomNavLayout.hiddenKey);
    expect(hiddenBefore, isNotEmpty);

    final store = LocalStore(prefs);
    addTearDown(store.dispose);
    final stations = ExePluginStations(
      supportDirectoryProvider: () async =>
          Directory('${tempDir.path}/exe_c4')..createSync(recursive: true),
    );
    final previousRegistryStore = ExePluginStations.registryStore;
    ExePluginStations.registryStore = store;
    addTearDown(() => ExePluginStations.registryStore = previousRegistryStore);
    final pkgFile = File('${tempDir.path}/c4_chaoliu.exe')
      ..writeAsBytesSync(File('test/fixtures/chaoliu.exe').readAsBytesSync());
    final installed = await stations.installFromFile(pkgFile);
    expect(installed.manifest.pluginId, chaoliuId);
    await stations.uninstall(chaoliuId);
    expect(prefs.getString(BottomNavLayout.orderKey), orderBefore);
    expect(prefs.getString(BottomNavLayout.hiddenKey), hiddenBefore);
    expect(
      BottomNavLayout.load(prefs).hidden,
      BottomNavLayout.fromStored(orderBefore, hiddenBefore).hidden,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<LocalStore> pumpHome(
    WidgetTester tester, {
    required bool withExeSites,
  }) async {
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
    SharedPreferences.setMockInitialValues({
      'source': 'missav',
      'hiddenSites': '[]',
      'appThemeMode': 'purpleNeon',
    });
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    // 内置站手动登记（测试 profile 不放行内置站，同既有选站测）。
    SourceSite.importedSites['missav'] = const SourceSite(
      'missav',
      'MissAV',
      '',
      section: SourceSite.sectionVideo,
      origin: SourceSite.originBuiltin,
    );
    if (withExeSites) {
      SourceSite.importedSites['apk_chaoliu'] = const SourceSite(
        'apk_chaoliu',
        '🔞潮流AV',
        '',
        section: SourceSite.sectionVideo,
        origin: SourceSite.originImport,
        importType: 'py',
      );
      SourceSite.importedSites['jar:apk:jarplug'] = const SourceSite(
        'jar:apk:jarplug',
        'JAR插件站',
        '',
        section: SourceSite.sectionVideo,
        origin: SourceSite.originImport,
        importType: 'jar',
        importExt: 'com.example.jarplug',
      );
    }
    addTearDown(() {
      SourceSite.importedSites.remove('missav');
      SourceSite.importedSites.remove('apk_chaoliu');
      SourceSite.importedSites.remove('jar:apk:jarplug');
    });
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [homeRouteObserver],
        home: HomeScreen(repository: FixtureRepository(), store: store),
      ),
    );
    await settle(tester);
    for (
      var i = 0;
      i < 20 && find.byKey(const ValueKey('source-switch')).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byKey(const ValueKey('source-switch')), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('source-switch')).first);
    await settle(tester);
    expect(find.text('切换片库源'), findsOneWidget);
    return store;
  }

  testWidgets('.exe 托管站（py + jar 两行）只进插件区', (tester) async {
    await pumpHome(tester, withExeSites: true);
    expect(find.text('插件区（2）'), findsOneWidget);
    expect(find.text('导入区（0）'), findsOneWidget);
    // 切到插件区：两站都在。
    await tester.tap(find.byKey(const ValueKey('site-picker-zone-plugin')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('site-picker-row-apk_chaoliu')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('site-picker-row-jar:apk:jarplug')),
      findsOneWidget,
    );
    // 切到导入区：两站都不许漏进来。
    await tester.tap(find.byKey(const ValueKey('site-picker-zone-import')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('site-picker-row-apk_chaoliu')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('site-picker-row-jar:apk:jarplug')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有 .exe 站时插件区计数 0、只出空态不出站行', (tester) async {
    await pumpHome(tester, withExeSites: false);
    expect(find.text('插件区（0）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-picker-zone-plugin')));
    await settle(tester);
    expect(find.text('插件区还没有站，去小程序「插件」tab 安装一个'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site-picker-row-apk_chaoliu')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
