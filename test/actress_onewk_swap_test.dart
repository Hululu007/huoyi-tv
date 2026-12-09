// 纠正批（2026-12-01，用户 10:09 亲口纠正「我让你把演员
// 库首页站点换成1wk的你没有换，女优男优合并1wk的」）：
// 演员库框架换 1wk 的钉死例——分类框架为 1wk 集合、库分
// 类往 1wk 内容分类模糊映射、名单合并第三家是 1wk 不是
// MissAV、尾段回落表 1wk 第一优先（MJV/MissAV 降回落）、
// 地球站点筛选菜单 1wk 与 MissAV 都在列。
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_roster_sources.dart';
import 'package:moyi/actress/onewk_categories.dart';
import 'package:moyi/builtin_py_sites.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('1wk 分类框架', () {
    test('分类集与蜘蛛 _classes() 实表一致：去重后 76 类、原序', () {
      expect(kOnewkCategories, hasLength(76));
      expect(kOnewkCategories.first.tid, 'coded');
      expect(kOnewkCategories.first.name, '有码');
      final tids = kOnewkCategories.map((c) => c.tid).toList();
      // 蜘蛛原表 77 条自带一处重复：MYAV_TAGS 里「闷骚护」
      // 与「闷骚护士」共用同一令牌（站方数据如此）。同 tid
      // 点开是同一分类，本表按 tid 去重只留先出现的
      // 「视频·闷骚护」——留两条胶囊行会撞键崩页。
      expect(tids.toSet(), hasLength(76));
      expect(
        kOnewkCategories.where((c) => c.name.contains('闷骚')),
        hasLength(1),
      );
      expect(
        kOnewkCategories.singleWhere((c) => c.name.contains('闷骚')).name,
        '视频·闷骚护',
      );
      // 五区 + 索引/组/排行榜 + 视频在线都在框架里。
      for (final tid in [
        'western',
        'domestic',
        'unc',
        'fc2',
        'grp:coded_hot',
        'idx:coded_maker',
        'idx:coded_actress',
        'idx:coded_actor',
        'idx:coded_tag',
        'idx:western_actress',
        'idx:domestic_actress',
        'rank:daily',
        'rank:weekly',
        'rank:monthly',
        'myav',
      ]) {
        expect(tids, contains(tid), reason: '框架缺 $tid');
      }
      // MyAV 标签 43 + 年份 7，去重一条后 49。
      expect(tids.where((t) => t.startsWith('myavtag:')), hasLength(49));
    });

    test('标签名推导：MyAV 标签类取「视频·」后段、内容类取整名', () {
      final zhongwen = kOnewkCategories.firstWhere(
        (c) => c.name == '视频·中文字幕',
      );
      expect(onewkAssocTagName(zhongwen), '中文字幕');
      expect(onewkAssocTagName(onewkCategoryOf('coded')!), '有码');
      expect(onewkAssocTagName(onewkCategoryOf('domestic')!), '国产');
    });

    test('onewkCategoryOf 认 rowId 与带冒号的 tid 整串', () {
      expect(onewkCategoryOf('onewk:idx:coded_tag')?.name, '有码·TAG索引');
      expect(onewkCategoryOf('rank:daily')?.name, '排行榜·日榜');
      expect(onewkCategoryOf('onewk:coded')?.tid, 'coded');
      expect(onewkCategoryOf('genres'), isNull);
      expect(onewkCategoryOf('missav:release'), isNull);
    });

    test('分类行只出 1wk 框架（rowId 带 onewk: 前缀）', () {
      final row = onewkCategoryRow();
      expect(row, hasLength(76));
      expect(row.first.id, 'onewk:coded');
      expect(row.every((c) => c.id.startsWith('onewk:')), isTrue);
    });

    test('筛人语义：coded 总流 recent、排行榜 ranking、人物索引 roster', () {
      expect(onewkPersonsSemanticsOf('coded'), OnewkPersonsSemantics.recent);
      expect(
        onewkPersonsSemanticsOf('rank:weekly'),
        OnewkPersonsSemantics.ranking,
      );
      expect(
        onewkPersonsSemanticsOf('idx:coded_actress'),
        OnewkPersonsSemantics.roster,
      );
      expect(
        onewkPersonsSemanticsOf('idx:coded_actor'),
        OnewkPersonsSemantics.roster,
      );
      expect(
        onewkPersonsSemanticsOf('western'),
        OnewkPersonsSemantics.content,
      );
      expect(onewkPersonsSemanticsOf('unc'), OnewkPersonsSemantics.content);
    });
  });

  group('库分类 → 1wk 内容分类映射', () {
    test('onewkTidForDbName：五区精确/包含命中、马赛克护栏、不硬塞', () {
      expect(onewkTidForDbName('有码'), 'coded');
      expect(onewkTidForDbName('无码'), 'unc');
      expect(onewkTidForDbName('无码流出'), 'unc');
      expect(onewkTidForDbName('欧美'), 'western');
      expect(onewkTidForDbName('国产'), 'domestic');
      expect(onewkTidForDbName('FC2'), 'fc2');
      // 护栏：带「有码」的名字绝不进「无码」。
      expect(onewkTidForDbName('有码中字'), isNot('unc'));
      // 映射不上回 null（不硬塞）：中文字幕/素人在 1wk
      // 内容分类里没有对应类目。
      expect(onewkTidForDbName('中文字幕'), isNull);
      expect(onewkTidForDbName('素人'), isNull);
      expect(onewkTidForDbName(''), isNull);
    });

    test('buildOnewkMapping：命中归类、未命中留账（作品留总流）', () {
      final mapping = buildOnewkMapping(
        mains: const [
          (name: '有码', count: 100),
          (name: '无码', count: 40),
          (name: '欧美', count: 25),
          (name: '国产', count: 30),
          (name: '中文字幕', count: 60),
          (name: '高清中字字幕', count: 12),
        ],
        brands: const [(brand: 'fc2ppv', count: 8)],
      );
      expect(mapping.mainsFor('coded'), ['有码']);
      expect(mapping.mainsFor('unc'), ['无码']);
      expect(mapping.mainsFor('western'), ['欧美']);
      expect(mapping.mainsFor('domestic'), ['国产']);
      expect(mapping.brandsFor('fc2'), ['fc2ppv']);
      // 未命中两项留账、不进任何分类（作品仍在 coded 总流）。
      expect(mapping.unmatchedMains.map((m) => m.name), [
        '中文字幕',
        '高清中字字幕',
      ]);
      // 覆盖率口径：主分类按作品数计 195/267 已映射。
      final total = 100 + 40 + 25 + 30 + 60 + 12;
      final mapped = total - 60 - 12;
      expect(mapped, 195);
      expect(total, 267);
    });
  });

  group('尾段回落表（1wk 第一优先、MJV/MissAV 降回落）', () {
    test('回落只列语义明确对应的，不硬凑', () {
      expect(kOnewkToMjvTailCategory['coded'], 'content_news/all');
      expect(kOnewkToMjvTailCategory['unc'], 'reducing-mosaic_random/all');
      expect(kOnewkToMissavTailCategory['coded'], 'release');
      expect(kOnewkToMissavTailCategory['unc'], 'uncensored-leak');
      expect(kOnewkToMissavTailCategory['fc2'], 'fc2');
      expect(kOnewkToMissavTailCategory['rank:daily'], 'today-hot');
      expect(kOnewkToMissavTailCategory['rank:weekly'], 'weekly-hot');
      expect(kOnewkToMissavTailCategory['rank:monthly'], 'monthly-hot');
      // 欧美/国产在 MJV/MissAV 都没有对应类目：无回落。
      expect(kOnewkToMjvTailCategory.containsKey('western'), isFalse);
      expect(kOnewkToMissavTailCategory.containsKey('western'), isFalse);
      expect(kOnewkToMissavTailCategory.containsKey('domestic'), isFalse);
    });

    test('下钻回落：TAG→MJV 类型索引、片商→MissAV 发行商', () {
      expect(kOnewkDrillFallback['idx:coded_tag']?.$1, 'chaoliu');
      expect(kOnewkDrillFallback['idx:coded_tag']?.$2, 'mjv_genres');
      expect(kOnewkDrillFallback['idx:coded_maker']?.$1, 'missav');
      expect(kOnewkDrillFallback['idx:coded_maker']?.$2, 'makers');
      expect(kOnewkDrillFallback.containsKey('idx:coded_actress'), isFalse);
    });
  });

  group('名单合并第三家 = 1wk（OnewkRosterSource）', () {
    CatalogPage folderPage(List<(String, String, String)> rows) {
      return CatalogPage(
        [
          for (final row in rows)
            Drama(
              id: 'onewk:${row.$1}',
              source: 'onewk',
              sourceId: row.$1,
              title: row.$2,
              cover: row.$3,
              kind: 'folder',
              folderId: row.$1,
            ),
        ],
        hasMore: false,
      );
    }

    test('段序：五段索引依次出、女优在前男优殿后、第 6 页收尾', () async {
      final asked = <String>[];
      final source = OnewkRosterSource(
        catalog: ({required int page, required String category}) async {
          asked.add(category);
          return folderPage([
            ('lst:main:/a', '人物甲', 'https://img.test/a.jpg'),
            ('lst:main:/b', '人物乙', ''),
          ]);
        },
      );
      Future<ActressRosterPage> fetchPage(int page) => source.fetchRosterPage(
        page,
        fetch: (_, {headers = const {}, timeout = Duration.zero}) async =>
            throw StateError('HTTP fetch must not be used'),
      );
      final p1 = await fetchPage(1);
      expect(p1.persons.map((p) => p.name), ['人物甲', '人物乙']);
      expect(p1.persons.first.source, ActressRosterSourceId.onewk);
      expect(p1.persons.first.sex, '女');
      expect(p1.persons.first.avatarUrl, 'https://img.test/a.jpg');
      expect(p1.persons.first.sourceId, 'lst:main:/a');
      expect(p1.hasMore, isTrue);
      final p5 = await fetchPage(5);
      expect(p5.persons.first.sex, '男');
      expect(p5.hasMore, isFalse);
      final p6 = await fetchPage(6);
      expect(p6.persons, isEmpty);
      expect(p6.hasMore, isFalse);
      expect(asked, [
        'idx:coded_actress',
        'idx:coded_actor',
      ]);
    });

    test('非文件夹条目与空名不进名册', () async {
      final source = OnewkRosterSource(
        catalog: ({required int page, required String category}) async =>
            CatalogPage(
              const [
                Drama(
                  id: 'onewk:x',
                  source: 'onewk',
                  sourceId: 'SSIS-123',
                  title: '一部作品',
                ),
                Drama(
                  id: 'onewk:y',
                  source: 'onewk',
                  sourceId: 'lst:main:/c',
                  title: '  ',
                  kind: 'folder',
                  folderId: 'lst:main:/c',
                ),
              ],
              hasMore: false,
            ),
      );
      final page = await source.fetchRosterPage(
        1,
        fetch: (_, {headers = const {}, timeout = Duration.zero}) async =>
            throw StateError('HTTP fetch must not be used'),
      );
      expect(page.persons, isEmpty);
    });
  });

  group('地球站点筛选菜单对账', () {
    test('1wk 与 MissAV 都在选项里（片库恢复后）', () async {
      SharedPreferences.setMockInitialValues({'hiddenSites': '[]'});
      SourceSite.importedSites['onewk'] =
          BuiltinPySites.entryFor('onewk')!.site;
      SourceSite.importedSites['missav'] =
          BuiltinPySites.entryFor('missav')!.site;
      addTearDown(() {
        SourceSite.importedSites.remove('onewk');
        SourceSite.importedSites.remove('missav');
      });
      final store = LocalStore(await SharedPreferences.getInstance());
      final ids = actressSiteFilterOptions(store).map((o) => o.siteId).toList();
      expect(ids.first, 'all');
      expect(ids, contains('onewk'));
      expect(ids, contains('missav'));
      // chaoliu 由 mjv 项代表，不单独出。
      expect(ids, isNot(contains('chaoliu')));
      expect(ids, contains('mjv'));
    });
  });
}
