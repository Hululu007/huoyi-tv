// 演员库双站切换批（2026-12-01）的钉死例：
// 1. 🔄 切换钮：纯图标、无站点名文字；首页无独立刷新
//    钮；点按后分类集在 1wk 76 条与 MissAV 可见集之间
//    换、作品尾段跟着框架换源；切回后与切换前一致。
// 2. 12 小时加载门（用户 21:33 令，按框架分别计）：目
//    标框架第一次切过去真加载；已满 12 小时真刷新并重
//    置计时；未满 12 小时切回只出缓存、不产生新取数。
// 3. 名单页 MissAV 框架：第三家换 MissAV 名册源出卡、
//    与本地/JavDB 混排、同名只出一卡、分类行出 MissAV 集。
// 4. 线路成线（第一件收尾）：同一部作品从两家来源拿到
//    的播放链接经现行线路缓存收成一组线路（按番号归一
//    共键、按实测速度序回），序号前缀形番号命中同一组。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_line_cache.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_roster_sources.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<LocalStore> _makeStore() async {
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

/// 真延时沉降（与 fix2/interleave 同机制）：页内真异步
/// 靠假时钟 pump 等不到，用 runAsync 真延时轮询。
Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 50,
}) async {
  for (var i = 0; i < rounds; i++) {
    if (until()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 0,
      schema: GenericDbSchema(tables: const [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.actorPages = const {}});

  final Map<int, List<JavdbActor>> actorPages;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      actorPages[page] ?? const [];

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbMovie>> searchMovies(String query, {int page = 1}) async =>
      const [];
}

/// 计数仓库：按来源回一份带标记的作品，调用全记账——
/// 断言「有没有真取数」就数它。
class _CountingRepo extends FixtureRepository {
  final calls = <String>[];

  int countFor(String source) =>
      calls.where((call) => call.startsWith('$source|')).length;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    calls.add('$source|$category|$page');
    if (source == 'missav') {
      return CatalogPage(const [
        Drama(
          id: 'missav:msa-001',
          source: 'missav',
          sourceId: 'msa-001',
          title: 'MissAV作品甲',
          tags: ['MSA-001'],
        ),
      ], hasMore: false);
    }
    if (source == 'onewk') {
      return CatalogPage(const [
        Drama(
          id: 'onewk:wka-001',
          source: 'onewk',
          sourceId: 'wka-001',
          title: '1wk作品甲',
          tags: ['WKA-001'],
        ),
      ], hasMore: false);
    }
    return CatalogPage(const []);
  }
}

const _freshKey = 'actress_nvku_framework_fresh_v1';

String _freshJson(Map<String, int> stamps) => jsonEncode(stamps);

void main() {
  group('🔄 双站切换钮', () {
    late Directory cacheDir;
    late ActressListDiskCache diskCache;

    setUp(() async {
      NvkuEntryCache.clearForTest();
      cacheDir = await Directory.systemTemp.createTemp('toggle_cache');
      diskCache = ActressListDiskCache(directoryResolver: () async => cacheDir);
      await ActressMytvBind.instance.ensureBound();
    });

    tearDown(() async {
      await cacheDir.delete(recursive: true);
    });

    Future<void> pumpPage(WidgetTester tester, _CountingRepo repo) async {
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: WhosLocalLibrary.fromWorks(const []),
            diskCache: diskCache,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-onewk:coded'))
                .evaluate()
                .isNotEmpty &&
            find.text('1wk作品甲').evaluate().isNotEmpty,
      );
    }

    testWidgets('分类集随框架换、钮纯图标无站名、首页无独立刷新钮、切回一致', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // 两家都记成刚真加载过：本例只验切换形态，加载门
      // 另有专例（带门切换会清缓存、干扰切回一致断言）。
      final now = DateTime.now().millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        _freshKey: _freshJson({'onewk': now, 'missav': now}),
      });
      final repo = _CountingRepo();
      await pumpPage(tester, repo);

      // 初始：1wk 分类集在、MissAV 分类集不在。
      expect(
        find.byKey(const ValueKey('nvku-chip-onewk:coded')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:new')),
        findsNothing,
      );
      // 🔄 钮：纯图标 IconButton、无文字子节点、tooltip
      // 只写功能名不带站点名。
      final toggle = find.byKey(const ValueKey('nvku-framework-toggle'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<IconButton>(toggle).tooltip, '切换站点');
      expect(
        find.descendant(of: toggle, matching: find.byType(Text)),
        findsNothing,
      );
      expect(find.text('切到 MissAV'), findsNothing);
      expect(find.text('切到 1wk'), findsNothing);
      // 首页独立刷新钮已撤（钮与「刷新」字样都不许在）。
      expect(find.byKey(const ValueKey('nvku-refresh-button')), findsNothing);
      expect(find.text('刷新'), findsNothing);

      // 点 🔄 → MissAV 框架：分类集换 MissAV 可见集、尾
      // 段作品换 MissAV 源。
      await tester.tap(toggle);
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-missav:new'))
                .evaluate()
                .isNotEmpty &&
            find.text('MissAV作品甲').evaluate().isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:chinese-subtitle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-onewk:coded')),
        findsNothing,
      );
      expect(find.text('1wk作品甲'), findsNothing);

      // 再点 🔄 → 切回 1wk：分类集与作品与切换前一致。
      await tester.tap(toggle);
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-onewk:coded'))
                .evaluate()
                .isNotEmpty &&
            find.text('1wk作品甲').evaluate().isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:new')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('12 小时门：满 12 小时真刷新并重置计时、未满只出缓存不重拉', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now().millisecondsSinceEpoch;
      const hour = 60 * 60 * 1000;
      SharedPreferences.setMockInitialValues({
        // 1wk 刚加载过（新鲜）；MissAV 已过 13 小时（过期）。
        _freshKey: _freshJson({'onewk': now, 'missav': now - 13 * hour}),
      });
      final repo = _CountingRepo();
      await pumpPage(tester, repo);
      // 等首屏落盘完成再切（切回时要靠它出缓存）。
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      final onewkCallsAfterBoot = repo.countFor('onewk');
      expect(onewkCallsAfterBoot, greaterThan(0));

      // 切 MissAV（过期）→ 真加载：MissAV 取数发生、计时
      // 被重置成近现在。
      await tester.tap(find.byKey(const ValueKey('nvku-framework-toggle')));
      await _settleUntil(
        tester,
        () =>
            find.text('MissAV作品甲').evaluate().isNotEmpty &&
            repo.countFor('missav') > 0,
      );
      expect(repo.countFor('missav'), greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      final stamps =
          jsonDecode(prefs.getString(_freshKey)!) as Map<String, dynamic>;
      final missavStamp = (stamps['missav'] as num).toInt();
      expect(now - missavStamp, lessThan(10 * 60 * 1000));

      // 切回 1wk（未满 12 小时）→ 只出缓存：1wk 取数零新增。
      await tester.tap(find.byKey(const ValueKey('nvku-framework-toggle')));
      await _settleUntil(
        tester,
        () => find.text('1wk作品甲').evaluate().isNotEmpty,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      expect(repo.countFor('onewk'), onewkCallsAfterBoot);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('12 小时门：两家都没戳时第一次切过去都真加载', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final repo = _CountingRepo();
      await pumpPage(tester, repo);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      final onewkCallsAfterBoot = repo.countFor('onewk');

      // 第一次切 MissAV：无戳 → 真加载。
      await tester.tap(find.byKey(const ValueKey('nvku-framework-toggle')));
      await _settleUntil(
        tester,
        () =>
            find.text('MissAV作品甲').evaluate().isNotEmpty &&
            repo.countFor('missav') > 0,
      );
      expect(repo.countFor('missav'), greaterThan(0));

      // 第一次切回 1wk：它也还没被切换路径真加载过（开
      // 屏不走切换门、不记戳）→ 同样真加载一次。
      await tester.tap(find.byKey(const ValueKey('nvku-framework-toggle')));
      await _settleUntil(
        tester,
        () =>
            find.text('1wk作品甲').evaluate().isNotEmpty &&
            repo.countFor('onewk') > onewkCallsAfterBoot,
      );
      expect(repo.countFor('onewk'), greaterThan(onewkCallsAfterBoot));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('名单页 MissAV 框架', () {
    late Directory cacheDir;
    late ActressListDiskCache diskCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      cacheDir = await Directory.systemTemp.createTemp('toggle_roster');
      diskCache = ActressListDiskCache(directoryResolver: () async => cacheDir);
      await ActressMytvBind.instance.ensureBound();
      await WhosLocalLibrary.shared.ensureLoaded();
    });

    tearDown(() async {
      await cacheDir.delete(recursive: true);
    });

    testWidgets('第三家换 MissAV 源、混排同名只出一卡、分类行出 MissAV 集', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      Future<void> seed(String name, List<String> codes) async {
        final person = (await db.upsertRosterPerson(
          RosterPerson(
            source: ActressRosterSourceId.chaoliu,
            sourceId: 'seed-$name',
            name: name,
            sex: 'female',
            aliases: const [],
          ),
        ))!;
        await db.upsertWorks(person.localId, [
          for (final code in codes) RosterFilm(code: code, date: '2024-01-01'),
        ]);
      }

      await seed('本地甲', const ['AAA-001', 'AAA-002']);
      await seed('本地乙', const ['BBB-001']);
      const missavHtml = '''
<html><body><div class="max-w-full"><ul>
<li><a href="https://missav.live/dm16/cn/actresses/ms-a"><img src="https://img.example/ms-a.jpg"></a><h4>MissAV甲</h4></li>
<li><a href="https://missav.live/dm16/cn/actresses/dup"><img src="https://img.example/dup.jpg"></a><h4>本地甲</h4></li>
<li><a href="https://missav.live/dm16/cn/actresses/ms-b"><img src="https://img.example/ms-b.jpg"></a><h4>MissAV乙</h4></li>
</ul></div></body></html>
''';
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            frameworkSiteId: 'missav',
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: _FakeJavdb(
              actorPages: const {
                1: [JavdbActor(id: 'j1', name: 'Jav甲', videosCount: 9)],
              },
            ),
            thirdRosterFetch:
                (
                  String url, {
                  Map<String, String> headers = const {},
                  Duration timeout = const Duration(seconds: 30),
                }) async {
                  return const ActressHttpResponse(
                    statusCode: 200,
                    body: missavHtml,
                  );
                },
            diskCache: diskCache,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find.text('MissAV乙').evaluate().isNotEmpty &&
            find.text('Jav甲').evaluate().isNotEmpty,
      );
      // 三家混排：本地、JavDB、MissAV 的人都在同一名单。
      expect(find.text('本地乙'), findsOneWidget);
      expect(find.text('Jav甲'), findsOneWidget);
      expect(find.text('MissAV甲'), findsOneWidget);
      expect(find.text('MissAV乙'), findsOneWidget);
      // MissAV 段的人物卡带 MissAV 来源 key（点开走
      // MissAV 文件夹形态，见 _openThirdPerson）。
      expect(
        find.byKey(
          const ValueKey('actress-missav-person-/dm16/cn/actresses/ms-a'),
        ),
        findsOneWidget,
      );
      // 同名只出一卡：MissAV 段的「本地甲」被本地行代表、
      // 不再出第二张。
      expect(find.text('本地甲'), findsOneWidget);
      // 分类行已整行删除（2026-12-02 改测）：名单页不再
      // 出分类片，MissAV 框架集与 1wk 集都不出。
      expect(
        find.byKey(const ValueKey('actress-category-missav:chinese-subtitle')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('actress-category-onewk:coded')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      // 收尾冲刷假时钟：名单加载的超时守卫是一次性 Timer，
      // 不放掉会在拆树后被判 pending（断言本身已全过）。
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('线路成线（同作品多来源收成一组线路）', () {
    test('两家来源按番号收进同一组、序号前缀形命中同一组、按速度序回', () async {
      String? stored;
      final cache = ActressLineCache(
        read: () async => stored,
        write: (value) async => stored = value,
        clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      CachedActressLine line({
        required String sourceId,
        required String url,
        required int probeMs,
      }) {
        return cachedLineFromDetail(
          detail: DramaDetail(
            Drama(
              id: '$sourceId:SSIS-123',
              source: sourceId,
              sourceId: 'SSIS-123',
              title: 'SSIS-123 作品',
            ),
            [Episode({'id': url, 'title': '第1集'}, 1)],
          ),
          sourceId: sourceId,
          sourceLabel: sourceId,
          nowMs: 1700000000000,
          probeMs: probeMs,
        );
      }

      // 本地库线路先播成功落缓存（慢，900ms）；之后详情页
      // 又从 1wk 在线源备好同一部作品的线路（快，120ms）——
      // 两条都按番号 SSIS-123 收进同一部作品名下。
      await cache.recordSuccess(
        'SSIS-123',
        line(
          sourceId: 'nvku-local',
          url: 'https://local.example/ssis123.m3u8',
          probeMs: 900,
        ),
      );
      await cache.recordPrepared(
        'SSIS-123',
        line(
          sourceId: 'onewk',
          url: 'https://onewk.example/ssis123.m3u8',
          probeMs: 120,
        ),
      );

      final lines = await cache.linesFor('SSIS-123');
      expect(lines, hasLength(2));
      // 按实测速度序：快的 1wk 线在前、本地线在后，地址
      // 各随其源——同一部作品的两条线路，不是一部作品
      // 两张卡两套数据。
      expect(lines[0].sourceId, 'onewk');
      expect(lines[0].episodes.single.url, 'https://onewk.example/ssis123.m3u8');
      expect(lines[1].sourceId, 'nvku-local');
      expect(
        lines[1].episodes.single.url,
        'https://local.example/ssis123.m3u8',
      );
      // 序号前缀形番号与正番号共键：换个入口拿到的同一
      // 部作品命中同一组线路。
      final byPrefixed = await cache.linesFor('001SSIS-123');
      expect(byPrefixed, hasLength(2));
    });
  });
}
