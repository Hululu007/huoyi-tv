// 网盘媒体墙改版（2026-12-01 用户令）：
// - 顶部精简：切换片/页内搜索栏/文件夹钮/刷新钮全删，设置在右上角；
// - 分类新增国家/年代段（成人体系推导，只读记录字段）；
// - 横版卡取图口径：fanart＞剧照＞海报；
// - 全局搜索出「网盘」段，点结果经预置缓存进打开分发。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/drive_media_wall.dart';
import 'package:moyi/cloud_scrape/drive_search.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/cloud_scrape/site_declarations.dart';
import 'package:moyi/global_search_page.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/multimedia_screen.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _pan115 = SourceSite('cloud:pan115', '115网盘', '');
const _quark = SourceSite('cloud:quark', '夸克网盘', '');

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

ScrapeRecord _record({
  required String key,
  required ScrapeKind kind,
  required int updatedAtMs,
  String status = 'scraped',
  String code = '',
  String fileName = '',
  String fingerprint = '',
  ScrapedMeta? meta,
}) => ScrapeRecord(
  key: key,
  fileName: fileName.isEmpty ? key : fileName,
  kind: kind,
  code: code,
  status: status,
  updatedAtMs: updatedAtMs,
  meta: meta,
  fingerprint: fingerprint.isEmpty
      ? 'pan115|$key|${fileName.isEmpty ? key : fileName}'
      : fingerprint,
);

WallEntry _entry({
  required String key,
  required ScrapeKind kind,
  ScrapedMeta meta = const ScrapedMeta(
    title: '作品',
    coverUrl: 'https://img.example/c.jpg',
  ),
  int updatedAtMs = 1000,
}) => WallEntry(
  _record(key: key, kind: kind, updatedAtMs: updatedAtMs, meta: meta),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('国家分桶推导（成人体系）', () {
    test('分型直推：有码/无码/FC2/素人/连写→日本，国产→国产，欧美→欧美', () {
      for (final kind in [
        ScrapeKind.coded,
        ScrapeKind.uncensored,
        ScrapeKind.fc2,
        ScrapeKind.amateur,
        ScrapeKind.cidJoined,
      ]) {
        expect(wallCountryOf(_entry(key: 'pan115:a', kind: kind)), '日本');
      }
      expect(
        wallCountryOf(_entry(key: 'pan115:a', kind: ScrapeKind.guochan)),
        '国产',
      );
      // 自拍（刮削重做批新立的一等分型）归国产。
      expect(
        wallCountryOf(_entry(key: 'pan115:a', kind: ScrapeKind.zipai)),
        '国产',
      );
      expect(
        wallCountryOf(_entry(key: 'pan115:a', kind: ScrapeKind.western)),
        '欧美',
      );
    });

    test('普通影视靠 genres 国家词推，推不出归其他；未识别不进国家段', () {
      expect(
        wallCountryOf(
          _entry(
            key: 'pan115:a',
            kind: ScrapeKind.normal,
            meta: const ScrapedMeta(
              title: '韩剧',
              coverUrl: 'https://img.example/c.jpg',
              genres: ['韩国', '剧情'],
            ),
          ),
        ),
        '韩国',
      );
      expect(
        wallCountryOf(
          _entry(
            key: 'pan115:a',
            kind: ScrapeKind.normal,
            meta: const ScrapedMeta(
              title: '无国别',
              coverUrl: 'https://img.example/c.jpg',
              genres: ['动作'],
            ),
          ),
        ),
        '其他',
      );
      expect(
        wallCountryOf(_entry(key: 'pan115:a', kind: ScrapeKind.unknown)),
        isNull,
      );
    });

    test('分组只出有内容的国家、组序固定、计数为真数', () {
      final groups = groupWallEntriesByCountry([
        _entry(key: 'pan115:j1', kind: ScrapeKind.coded, updatedAtMs: 300),
        _entry(key: 'pan115:j2', kind: ScrapeKind.fc2, updatedAtMs: 200),
        _entry(key: 'pan115:c1', kind: ScrapeKind.guochan, updatedAtMs: 100),
        _entry(key: 'pan115:u1', kind: ScrapeKind.unknown, updatedAtMs: 400),
      ]);
      expect(groups.map((g) => g.$1), ['日本', '国产']);
      expect(groups.first.$2.map((e) => e.record.key), [
        'pan115:j1',
        'pan115:j2',
      ]);
      expect(groups.last.$2.length, 1);
    });
  });

  group('年代分桶推导', () {
    WallEntry y(String key, String year, {int updatedAtMs = 1000}) => _entry(
      key: key,
      kind: ScrapeKind.coded,
      updatedAtMs: updatedAtMs,
      meta: ScrapedMeta(
        title: '作品$key',
        coverUrl: 'https://img.example/c.jpg',
        year: year,
      ),
    );

    test('近5年逐年、再往前按年代合并、2000年前归更早、无年份不归', () {
      final groups = groupWallEntriesByYear(
        [
          y('pan115:a', '2026'),
          y('pan115:b', '2025'),
          y('pan115:c', '2022'),
          y('pan115:d', '2021'),
          y('pan115:e', '2015'),
          y('pan115:f', '2003'),
          y('pan115:g', '1995'),
          y('pan115:h', ''),
        ],
        currentYear: 2026,
      );
      expect(groups.map((g) => g.$1), [
        '2026',
        '2025',
        '2022',
        '2020年代',
        '2010年代',
        '2000年代',
        '更早',
      ]);
      expect(groups.firstWhere((g) => g.$1 == '2020年代').$2.single.record.key, 'pan115:d');
      expect(groups.last.$2.single.record.key, 'pan115:g');
    });

    test('年份回落发行日期也能分桶；非法年份不归', () {
      final groups = groupWallEntriesByYear(
        [
          _entry(
            key: 'pan115:a',
            kind: ScrapeKind.coded,
            meta: const ScrapedMeta(
              title: '作品',
              coverUrl: 'https://img.example/c.jpg',
              releaseDate: '2024-03-01',
            ),
          ),
          y('pan115:b', '1800'),
          y('pan115:c', 'abcd'),
        ],
        currentYear: 2026,
      );
      expect(groups.map((g) => g.$1), ['2024']);
    });
  });

  group('分型段数据驱动', () {
    test('记录里有的分型一个不滤：全部枚举值都成组，未识别殿后', () {
      final entries = [
        for (final (i, kind) in ScrapeKind.values.indexed)
          _entry(key: 'pan115:k$i', kind: kind, updatedAtMs: 100 + i),
      ];
      final groups = groupWallEntries(entries);
      // 2026-12-02 分类口径批：分组键改分类名——夹具无源站
      // 分类，组名即各分型中文名（kindLabel），集合与枚举
      // 一一对应；未识别殿后、国产排第一的优先序不变。
      expect(groups.map((g) => g.$1).toSet(), {
        for (final kind in ScrapeKind.values) kindLabel(kind),
      });
      expect(groups.last.$1, '未识别');
      // 优先序在前：国产组排第一（现行主类型优先序）。
      expect(groups.first.$1, '国产');
    });
  });

  group('横版卡取图口径', () {
    test('fanart 优先，其次剧照首张，最后海报', () {
      final withFanart = _entry(
        key: 'pan115:a',
        kind: ScrapeKind.coded,
        meta: const ScrapedMeta(
          title: '作品',
          coverUrl: 'https://img.example/cover.jpg',
          fanartUrl: 'https://img.example/fanart.jpg',
          stills: ['https://img.example/still.jpg'],
        ),
      );
      expect(withFanart.landscapeImage, 'https://img.example/fanart.jpg');
      final withStills = _entry(
        key: 'pan115:a',
        kind: ScrapeKind.coded,
        meta: const ScrapedMeta(
          title: '作品',
          coverUrl: 'https://img.example/cover.jpg',
          stills: ['https://img.example/still.jpg'],
        ),
      );
      expect(withStills.landscapeImage, 'https://img.example/still.jpg');
      final coverOnly = _entry(key: 'pan115:a', kind: ScrapeKind.coded);
      expect(coverOnly.landscapeImage, 'https://img.example/c.jpg');
    });
  });

  group('全局搜索网盘腿（纯逻辑）', () {
    final records = [
      _record(
        key: 'pan115:m1',
        kind: ScrapeKind.normal,
        updatedAtMs: 300,
        fileName: '海岛之恋.mp4',
        meta: const ScrapedMeta(
          title: '海岛之恋',
          coverUrl: 'https://img.example/m1.jpg',
        ),
      ),
      _record(
        key: 'pan115:e1',
        kind: ScrapeKind.coded,
        updatedAtMs: 200,
        code: 'SSIS-123',
        fileName: 'SSIS-123.mp4',
        meta: const ScrapedMeta(
          title: '番号作品',
          coverUrl: 'https://img.example/e1.jpg',
          code: 'SSIS-123',
        ),
      ),
      // 没刮成：不进结果。
      _record(
        key: 'pan115:z1',
        kind: ScrapeKind.coded,
        updatedAtMs: 400,
        status: 'failed',
        fileName: 'SSIS-123 未刮.mp4',
      ),
    ];

    test('标题命中出结果，没刮成的不出', () {
      final hits = searchDriveRecords(records, '海岛', hiddenKeys: const {});
      expect(hits.map((e) => e.record.key), ['pan115:m1']);
    });

    test('番号归一命中：无横杠小写、带序号前缀、片段都认', () {
      for (final q in ['ssis123', 'SSIS-123', '001SSIS-123', 'SSIS-12']) {
        final hits = searchDriveRecords(records, q, hiddenKeys: const {});
        expect(
          hits.map((e) => e.record.key),
          ['pan115:e1'],
          reason: '查询 $q 应命中 SSIS-123 且不带出未刮成的 z1',
        );
      }
    });

    test('隐藏集合（广告）不进结果；不命中回空', () {
      expect(
        searchDriveRecords(records, '海岛', hiddenKeys: {'pan115:m1'}),
        isEmpty,
      );
      expect(searchDriveRecords(records, '不存在的词', hiddenKeys: const {}), isEmpty);
    });
  });

  group('网盘页顶部精简（组件）', () {
    late Directory docsDir;

    setUp(() async {
      docsDir = await Directory.systemTemp.createTemp('drive_revamp_test');
      PathProviderPlatform.instance = _FakePathProvider(docsDir.path);
      // 后台自动队列单例的落盘库预写新鲜记录，防它在测试里
      // 真跑刮削链残留定时器（与 drive_media_wall_test 同口径）。
      final runnerStore = ScrapeStore.atPath(
        '${docsDir.path}/cloud_scrape_store.json',
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (key, fingerprint) in [
        ('pan115:f1', '|pan115:f1|剧集'),
        ('pan115:e1', '|pan115:e1|仙剑 第1集.mp4'),
        ('pan115:m1', '|pan115:m1|电影A.mp4'),
      ]) {
        await runnerStore.put(
          _record(
            key: key,
            kind: ScrapeKind.unknown,
            updatedAtMs: now,
            fingerprint: fingerprint,
          ),
        );
      }
    });

    tearDown(() async {
      if (await docsDir.exists()) await docsDir.delete(recursive: true);
    });

    testWidgets('顶部只剩右上角设置（标题已摘）：切换片/搜索栏/文件夹/刷新全无', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      SharedPreferences.setMockInitialValues({});
      final localStore = LocalStore(await SharedPreferences.getInstance());
      addTearDown(localStore.dispose);
      final store = ScrapeStore.inMemory();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.put(
        _record(
          key: 'pan115:m1',
          kind: ScrapeKind.normal,
          updatedAtMs: now,
          fileName: '电影A.mp4',
          meta: const ScrapedMeta(
            title: '电影甲',
            coverUrl: 'https://img.example/m1.jpg',
            rating: 8.5,
            year: '2024',
            mediaType: 'movie',
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultimediaScreen(
              repository: _RevampFakeRepository(),
              store: localStore,
              driveSites: const [_pan115, _quark],
              onOpenDrama: (_) {},
              metadataFetcher:
                  ({required String title, String? year, String? typeHint}) async =>
                      null,
              coverFetcher: (_) async => '',
              scrapeStoreLoader: () async => store,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // 删掉的控件一个都不许在。
      expect(find.byKey(const ValueKey('multimedia-drive-chip-all')), findsNothing);
      expect(
        find.byKey(const ValueKey('multimedia-drive-chip-cloud:pan115')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('multimedia-search')), findsNothing);
      expect(find.byKey(const ValueKey('multimedia-refresh')), findsNothing);
      expect(find.byKey(const ValueKey('multimedia-view-toggle')), findsNothing);
      // 标题「网盘」已按 2026-12-01 晚间续令摘掉、设置钮在，
      // 墙面照常（全部网盘口径）。
      expect(find.text('网盘'), findsNothing);
      expect(
        find.byKey(const ValueKey('multimedia-scrape-settings')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('drive-media-wall')), findsOneWidget);
      // 国家/年份段已上墙（种子一条 2024 日本…本条是 normal
      // 无 genres → 国家「其他」、年代「2024」）。
      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      Future<void> scrollWallUntil(Finder target) async {
        for (var i = 0; i < 15 && target.evaluate().isEmpty; i++) {
          await tester.drag(wallList, const Offset(0, -300));
          await tester.pump();
        }
      }

      await scrollWallUntil(find.byKey(const ValueKey('wall-country-其他')));
      expect(find.byKey(const ValueKey('wall-country-其他')), findsOneWidget);
      await scrollWallUntil(find.byKey(const ValueKey('wall-year-2024')));
      expect(find.byKey(const ValueKey('wall-year-2024')), findsOneWidget);
    });
  });

  group('全局搜索网盘段（组件）', () {
    testWidgets('出网盘段，点结果经预置缓存进打开分发', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final localStore = LocalStore(await SharedPreferences.getInstance());
      addTearDown(localStore.dispose);
      final repository = _RevampFakeRepository();
      Drama? opened;
      final entry = _entry(
        key: 'pan115:e1',
        kind: ScrapeKind.coded,
        meta: const ScrapedMeta(
          title: '番号作品',
          coverUrl: 'https://img.example/e1.jpg',
          code: 'SSIS-123',
          releaseDate: '2024-01-01',
        ),
      );
      // _entry 的记录 fileName 是 key 本身；搜索点开要凭文件
      // 名预置，换成带真实文件名的记录重建条目。
      final entryWithName = WallEntry(
        _record(
          key: 'pan115:e1',
          kind: ScrapeKind.coded,
          updatedAtMs: 200,
          code: 'SSIS-123',
          fileName: 'SSIS-123.mp4',
          meta: entry.meta,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GlobalSearchPage(
            repository: repository,
            store: localStore,
            initialQuery: 'SSIS',
            onOpenDrama: (drama) => opened = drama,
            videoSearchOverride: (_, _) async => CatalogPage(const []),
            bookSearchOverride: (_, _, _) async {},
            driveSearchOverride: (_) async => [entryWithName],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('网盘'), findsOneWidget);
      expect(find.text('网盘资源 · 1'), findsOneWidget);
      expect(find.text('番号作品'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('global-search-drive-pan115:e1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.primeCalls, ['pan115|e1|SSIS-123.mp4']);
      expect(opened, isNotNull);
      expect(opened!.id, 'pan115:e1');
      expect(opened!.source, 'cloud:pan115');
    });

    testWidgets('网盘腿无结果时不渲染网盘段', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final localStore = LocalStore(await SharedPreferences.getInstance());
      addTearDown(localStore.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: GlobalSearchPage(
            repository: _RevampFakeRepository(),
            store: localStore,
            initialQuery: 'SSIS',
            onOpenDrama: (_) {},
            videoSearchOverride: (_, _) async => CatalogPage(const []),
            bookSearchOverride: (_, _, _) async {},
            driveSearchOverride: (_) async => const [],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('网盘'), findsNothing);
      expect(find.text('暂无结果'), findsOneWidget);
    });
  });
}

class _RevampFakeRepository extends FixtureRepository {
  final primeCalls = <String>[];

  @override
  Future<bool> primeCloudFileEntry({
    required String providerId,
    required String fileId,
    required String fileName,
  }) async {
    primeCalls.add('$providerId|$fileId|$fileName');
    return true;
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    if (source == 'cloud:pan115' && category.isEmpty && query.isEmpty) {
      return CatalogPage([
        Drama(id: 'pan115:m1', source: source, title: '电影A.mp4', kind: 'video'),
      ]);
    }
    return CatalogPage(const []);
  }
}
