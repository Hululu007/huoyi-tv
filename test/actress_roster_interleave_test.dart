// 名单三家混排（2026-12-01 20:50 用户定版：「演员：
// 1wk、JavDB、本地数据库三家合并，结合在线与本地混
// 排；相同的人按播放链接线路来」）的钉死例：
// 1. 名单：本地/JavDB/1wk 轮转交错成一个流（不按来源
//    分段拼接）；同名女优横跨本地＋1wk 只出一张卡（本
//    地行代表她、作品数不相加）。
// 2. 女优×分类作品页：同番号作品横跨本地＋1wk 在线两
//    源（各带不同播放链接）只出一张卡，在线独有作品
//    照常补进同一个流（链接成线在详情页按番号收，本
//    测钉页面层的只出一卡）。
// 本文件原为 actress_home_onewk_purge_test 的合并部分；
// 摘净部分已随 2026-12-01 21:13 用户改令（不摘了）撤
// 除，合并部分按同令冻结保留、等续派。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_category_works_page.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mounted_merge.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/actress/onewk_categories.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

/// 真延时沉降（与 keepalive/loadfix 同机制）：页内真异步
/// （开库/落盘缓存/合并段取数）靠假时钟 pump 等不到，用
/// runAsync 真延时轮询到条件成立。
Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    if (until()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 50));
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

void main() {
  group('名单三家混排（本地＋JavDB＋1wk）', () {
    late Directory cacheDir;
    late ActressListDiskCache diskCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      cacheDir = await Directory.systemTemp.createTemp('purge_roster_cache');
      diskCache = ActressListDiskCache(directoryResolver: () async => cacheDir);
      await ActressMytvBind.instance.ensureBound();
      await WhosLocalLibrary.shared.ensureLoaded();
    });

    Future<void> seedLocal(MemoryActressDatabase db) async {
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

      // 作品数 2 > 1：默认按作品数排序时本地甲在本地乙前。
      await seed('本地甲', const ['AAA-001', 'AAA-002']);
      await seed('本地乙', const ['BBB-001']);
    }

    testWidgets('轮转交错成一个流、同名跨源只出一卡', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await seedLocal(db);
      Drama folder(String id, String name) => Drama(
        id: 'onewk:$id',
        source: 'onewk',
        sourceId: id,
        title: name,
        kind: 'folder',
        folderId: id,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: _FakeJavdb(
              actorPages: const {
                1: [
                  JavdbActor(id: 'j1', name: 'Jav甲', videosCount: 9),
                  JavdbActor(id: 'j2', name: 'Jav乙', videosCount: 8),
                ],
              },
            ),
            onewkCatalog: ({required int page, required String category}) async {
              if (category == 'idx:coded_actress') {
                return CatalogPage([
                  folder('lst:wk-a', '1wk甲'),
                  // 与本地同名：合并去重后不许再出第二张卡。
                  folder('lst:dup', '本地甲'),
                  folder('lst:wk-b', '1wk乙'),
                ], hasMore: false);
              }
              return CatalogPage(const []);
            },
            diskCache: diskCache,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find.text('1wk乙').evaluate().isNotEmpty &&
            find.text('Jav乙').evaluate().isNotEmpty,
      );
      // 同名只出一卡（本地行代表她）。
      expect(find.text('本地甲'), findsOneWidget);
      // 作品数取代表行（本地行）的真数、不相加（双站切
      // 换批补钉）：本地甲本地 2 部——卡上只许是「约 2
      // 部」一份，不许把 JavDB 的计数（Jav甲 9 部那套）
      // 或 1wk 份叠进来；本地乙 1 部同理。
      expect(find.text('约 2 部'), findsOneWidget);
      expect(find.text('约 1 部'), findsOneWidget);
      // 混排序：按卡片位置（行、列）读序，必须是三家轮转
      // 交错，而不是本地整段→JavDB 整段→1wk 整段。
      const names = ['本地甲', 'Jav甲', '1wk甲', '本地乙', 'Jav乙', '1wk乙'];
      final positions = <String, Offset>{
        for (final name in names) name: tester.getTopLeft(find.text(name)),
      };
      final ordered = [...names]..sort((a, b) {
        final pa = positions[a]!;
        final pb = positions[b]!;
        final row = (pa.dy - pb.dy).abs() < 1 ? 0 : pa.dy.compareTo(pb.dy);
        return row != 0 ? row : pa.dx.compareTo(pb.dx);
      });
      expect(ordered, names);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('女优×分类作品页（同番号两源只出一卡）', () {
    late Directory mountDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      // 临时目录必须在 setUp（真异步区）建：testWidgets 本体
      // 在假时钟区里，真 IO 的 Future 永远等不到完成。
      mountDir = await Directory.systemTemp.createTemp('purge_assoc');
      await ActressMytvBind.instance.ensureBound();
    });

    testWidgets('本地 SSIS-123 与 1wk 在线同番号份合并成一张卡', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final person = (await db.upsertRosterPerson(
        RosterPerson(
          source: ActressRosterSourceId.chaoliu,
          sourceId: 'seed-混排甲',
          name: '混排甲',
          sex: 'female',
          aliases: const [],
        ),
      ))!;
      // 本地份：带本地播放链接的 SSIS-123（链接在库行里，
      // 点卡进详情出本地线路）。
      await db.upsertWorks(person.localId, const [
        RosterFilm(code: 'SSIS-123', date: '2024-01-01', category: '有码'),
      ]);
      final mounted = ActressMountedMergeService(
        store: MountedLibraryStore(directoryResolver: () async => mountDir),
        overlayStore: MountedOverlayStore(
          directoryResolver: () async => mountDir,
        ),
        readerOpener: (_) async => null,
        searcher: (entry, query, {offset = 0, limit = 30}) async => const [],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressCategoryWorksPage(
            person: person,
            category: onewkCategoryOf('onewk:coded')!,
            mapping: buildOnewkMapping(
              mains: const [(name: '有码', count: 1)],
            ),
            database: db,
            repository: _AssocLinesRepo(),
            store: store,
            javdbClient: _FakeJavdb(),
            mountedMerge: mounted,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('assoc-count-line'))
            .evaluate()
            .isNotEmpty,
      );
      final countText = tester
          .widget<Text>(find.byKey(const ValueKey('assoc-count-line')))
          .data!;
      // 本地 1（SSIS-123）＋在线 1（ONL-777 独有份）；
      // 1wk 的 SSIS-123 在线份与本地同番号，不另出卡。
      expect(countText, '共 2 部（本地 1 · 挂载 0 · 在线 1）');
      final ssisCards = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('assoc-work-SSIS-123'),
      );
      expect(ssisCards, findsOneWidget);
      final onlCards = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('assoc-work-ONL-777'),
      );
      expect(onlCards, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

/// 关联页在线腿假仓库：1wk 按名搜回「与本地同番号的
/// SSIS-123 在线份（带它自己的播放链接）＋在线独有
/// ONL-777」；其余源回空。
class _AssocLinesRepo extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    if (source == 'onewk' && query == '混排甲' && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'onewk:ssis-123',
          source: 'onewk',
          sourceId: 'ssis-123',
          title: 'SSIS-123 在线份',
          tags: ['SSIS-123'],
        ),
        Drama(
          id: 'onewk:onl-777',
          source: 'onewk',
          sourceId: 'onl-777',
          title: 'ONL-777 在线独有',
          tags: ['ONL-777'],
        ),
      ]);
    }
    return CatalogPage(const []);
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}
