// 网盘刮削重做批验收（2026-12-01，用户令「这种刮的不对
// 要删除刮削文件重来」＋19:28/19:29 收窄定版）：
// - 代次切换按误判类别失效：刮好的成人内容（番号正路＋
//   国产无番号＋自拍）逐字保留；容器夹伪作品与无证据默认
//   电视剧删掉重刮；瞎猜年份只清字段、本体保留
// - 手动入口：同口径失效后立即排队重刮，保留集不重刮
// - 容器夹不出作品记录（分类词夹＋只含子夹的夹）
// - 类型要有证据：无集号证据不许落「电视剧」；动画走
//   Bangumi 命中回「动漫」；松散检索站加标题相似度门槛
// - 假年份不再出现：粘连数字不当年份、错配条目年份不落账
// - 自拍一等分型、国产无番号按国产分型（不落电视剧）

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/adapters.dart';
import 'package:moyi/cloud_scrape/filename_type.dart';
import 'package:moyi/cloud_scrape/scrape_archive.dart';
import 'package:moyi/cloud_scrape/scrape_auto_runner.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_settings_page.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineHttp extends ScrapeHttp {
  @override
  Future<bool> acceptCover(String url, {required int minWidth}) async => true;

  @override
  Future<String?> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async => null;
}

/// 普通影视假适配器：恒回 tv 元数据＋2020 年份（复刻旧链
/// 「站点说 tv 就是 tv、年份照单全收」的输入形态）。
class _TvAdapter extends ScrapeAdapter {
  var calls = 0;

  @override
  String get id => 'tmdb';

  @override
  Set<ScrapeKind> get kinds => const {ScrapeKind.normal};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/x.jpg',
      year: '2020',
      mediaType: 'tv',
    );
  }
}

/// 标题检索型假适配器（国产/自拍链形态）：按声明分型回元数据。
class _TitleSearchAdapter extends ScrapeAdapter {
  _TitleSearchAdapter(this._kind);

  final ScrapeKind _kind;
  var calls = 0;

  @override
  String get id => 'cnmdb';

  @override
  Set<ScrapeKind> get kinds => {_kind};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/c.jpg',
    );
  }
}

class _CodedAdapter extends ScrapeAdapter {
  var calls = 0;

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => const {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/w800.jpg',
    );
  }
}

CloudScrapeService _service(
  Map<String, ScrapeAdapter> adapters,
  ScrapeStore store, {
  required Map<ScrapeKind, List<String>> chains,
}) {
  final settings = ScrapeSettings(
    siteEnabled: {for (final id in adapters.keys) id: true},
    chains: chains,
  );
  final engine = ScrapeEngine(
    http: _OfflineHttp(),
    settings: settings,
    adapters: adapters,
  );
  return CloudScrapeService(settings: settings, store: store, engine: engine);
}

ScrapeRecord _record(String key) => ScrapeRecord(
  key: key,
  fileName: '$key.mp4',
  kind: ScrapeKind.coded,
  code: 'SSIS-001',
  status: 'scraped',
  updatedAtMs: DateTime.now().millisecondsSinceEpoch,
  fingerprint: 'pan115|$key|SSIS-001.mp4',
);

int get _nowMs => DateTime.now().millisecondsSinceEpoch;

/// 旧代次混合记录夹具（19:28/19:29 验收样本全家桶）。
Map<String, ScrapeRecord> _legacyFixture() => {
  // 正路成人（番号形态）：逐字保留。
  'adult': ScrapeRecord(
    key: 'adult',
    fileName: 'SSIS-001.mp4',
    kind: ScrapeKind.coded,
    code: 'SSIS-001',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '正路成人标题',
      coverUrl: 'https://img/a.jpg',
    ),
    category: '有码',
    fingerprint: 'pan115|adult|SSIS-001.mp4',
  ),
  // 国产无番号（关键词＋站点证据）：保留、分型不变。
  'guochan': ScrapeRecord(
    key: 'guochan',
    fileName: '麻豆传媒 某作品.mp4',
    kind: ScrapeKind.guochan,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '某作品',
      coverUrl: 'https://img/g.jpg',
    ),
    category: '国产成人',
    fingerprint: 'pan115|guochan|麻豆传媒 某作品.mp4',
  ),
  // 自拍：保留、分型不变。
  'zipai': ScrapeRecord(
    key: 'zipai',
    fileName: '推特网红自拍.mp4',
    kind: ScrapeKind.zipai,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '网红自拍',
      coverUrl: 'https://img/z.jpg',
    ),
    category: '自拍',
    fingerprint: 'pan115|zipai|推特网红自拍.mp4',
  ),
  // 无证据默认电视剧：删掉进重刮队列。
  'deftv': ScrapeRecord(
    key: 'deftv',
    fileName: '某动画.mp4',
    kind: ScrapeKind.normal,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '某动画',
      coverUrl: 'https://img/t.jpg',
      mediaType: 'tv',
    ),
    category: '电视剧',
    fingerprint: 'pan115|deftv|某动画.mp4',
  ),
  // 有集号证据的电视剧：保留。
  'eptv': ScrapeRecord(
    key: 'eptv',
    fileName: '某剧 第3集.mp4',
    kind: ScrapeKind.normal,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '某剧',
      coverUrl: 'https://img/e.jpg',
      mediaType: 'tv',
    ),
    category: '电视剧',
    fingerprint: 'pan115|eptv|某剧 第3集.mp4',
  ),
  // 容器夹伪作品：直接删。
  'box': ScrapeRecord(
    key: 'box',
    fileName: '全部',
    kind: ScrapeKind.normal,
    code: '',
    status: 'failed',
    updatedAtMs: _nowMs,
    category: '未识别',
    fingerprint: 'pan115|box|全部',
  ),
  // 瞎猜年份（错配条目落账）：只清年份、本体保留标过期。
  'badyear': ScrapeRecord(
    key: 'badyear',
    fileName: '某片.mp4',
    kind: ScrapeKind.normal,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '毫不相干的片子',
      coverUrl: 'https://img/b.jpg',
      year: '2020',
      mediaType: 'movie',
    ),
    category: '电影',
    fingerprint: 'pan115|badyear|某片.mp4',
  ),
  // 正路年份（标题对得上、年份来自命中条目）：保留不动。
  'goodyear': ScrapeRecord(
    key: 'goodyear',
    fileName: '某片 2019.mp4',
    kind: ScrapeKind.normal,
    code: '',
    status: 'scraped',
    updatedAtMs: _nowMs,
    meta: const ScrapedMeta(
      title: '某片',
      coverUrl: 'https://img/y.jpg',
      year: '2019',
      mediaType: 'movie',
    ),
    category: '电影',
    fingerprint: 'pan115|goodyear|某片 2019.mp4',
  ),
};

void main() {
  group('代次切换按误判类别失效', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('scrape_redo_');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('旧格式（裸 map）：成人/国产/自拍逐字保留，误判类删/清字段', () async {
      final path = '${tmp.path}/store.json';
      final fixture = _legacyFixture();
      await File(path).writeAsString(
        jsonEncode({
          for (final e in fixture.entries) e.key: e.value.toJson(),
        }),
      );
      final store = ScrapeStore.atPath(path);
      final all = await store.all();

      // 保留集逐字保留（记录＋指纹都不动）。
      for (final key in ['adult', 'guochan', 'zipai']) {
        expect(all[key]?.toJson(), fixture[key]!.toJson(), reason: key);
      }
      expect(all['guochan']!.category, '国产成人');
      expect(all['zipai']!.category, '自拍');
      // 有集号证据的电视剧保留；正路年份保留。
      expect(all['eptv']?.toJson(), fixture['eptv']!.toJson());
      expect(all['goodyear']!.meta!.year, '2019');
      // 误判类：无证据电视剧删、容器伪作品删。
      expect(all.containsKey('deftv'), isFalse);
      expect(all.containsKey('box'), isFalse);
      // 瞎猜年份：只清年份、本体保留、标过期重取。
      final cleansed = all['badyear']!;
      expect(cleansed.meta!.year, '');
      expect(cleansed.meta!.title, '毫不相干的片子');
      expect(cleansed.category, '电影');
      expect(cleansed.updatedAtMs, 0);
      expect(cleansed.fingerprint, fixture['badyear']!.fingerprint);
      // 失效后以当前代次信封落盘（升级只发生一次）。
      final raw =
          jsonDecode(await File(path).readAsString())
              as Map<String, dynamic>;
      expect(raw['generation'], kScrapeRecordGeneration);
      expect(
        (raw['records'] as Map).keys.toSet(),
        {'adult', 'guochan', 'zipai', 'eptv', 'badyear', 'goodyear'},
      );
    });

    test('异代次信封同样按误判类别失效（不是整体作废）', () async {
      final path = '${tmp.path}/store.json';
      final fixture = _legacyFixture();
      await File(path).writeAsString(
        jsonEncode({
          'generation': kScrapeRecordGeneration + 99,
          'records': {
            for (final e in fixture.entries) e.key: e.value.toJson(),
          },
        }),
      );
      final store = ScrapeStore.atPath(path);
      final all = await store.all();
      expect(all['adult']?.toJson(), fixture['adult']!.toJson());
      expect(all.containsKey('deftv'), isFalse);
      expect(all.containsKey('box'), isFalse);
    });

    test('当前代次信封原样读回（不触发失效）', () async {
      final path = '${tmp.path}/store.json';
      final fixture = _legacyFixture();
      await File(path).writeAsString(
        jsonEncode({
          'generation': kScrapeRecordGeneration,
          'records': {
            for (final e in fixture.entries) e.key: e.value.toJson(),
          },
        }),
      );
      final store = ScrapeStore.atPath(path);
      final all = await store.all();
      expect(all.length, fixture.length);
      expect(all['deftv']?.toJson(), fixture['deftv']!.toJson());
    });

    test('applyScrapeInvalidation 计数口径', () {
      final (survivors, result) = applyScrapeInvalidation(_legacyFixture());
      expect(result.deletedPseudoWorks, 1);
      expect(result.deletedDefaultTv, 1);
      expect(result.fieldCleansed, 1);
      expect(result.kept, 6);
      expect(survivors.length, 6);
    });

    test('clearAll 底层原语仍可全清（手动入口已不走它）', () async {
      final store = ScrapeStore.inMemory();
      await store.put(_record('k1'));
      await store.put(_record('k2'));
      expect((await store.all()).length, 2);
      await store.clearAll();
      expect(await store.all(), isEmpty);
    });
  });

  group('手动入口：只失效误判类并重刮', () {
    test('invalidateMisjudgedAndRescrape：成人记录不重刮、电视剧记录重刮', () async {
      final coded = _CodedAdapter();
      final tv = _TvAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'javdb': coded, 'tmdb': tv},
        store,
        chains: const {
          ScrapeKind.coded: ['javdb'],
          ScrapeKind.normal: ['tmdb'],
        },
      );
      final pages = <String, ScrapeFolderPage>{
        '|1': ScrapeFolderPage(
          items: [
            ScrapeDiscoverItem(
              key: 'pan115:a',
              fileName: 'SSIS-001.mp4',
              isFolder: false,
            ),
            ScrapeDiscoverItem(
              key: 'pan115:b',
              fileName: '某动画.mp4',
              isFolder: false,
            ),
          ],
          hasMore: false,
        ),
      };
      final runner = CloudScrapeAutoRunner.forTest(
        service: service,
        store: store,
        folderLister: (pid, folderId, page) async =>
            pages['$folderId|$page'] ??
            const ScrapeFolderPage(items: [], hasMore: false),
      );
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();
      expect(coded.calls, 1);
      final adultBefore = (await store.get('pan115:a'))!;
      // 模拟旧代次遗留的误判记录（无证据默认电视剧）。
      await store.put(
        ScrapeRecord(
          key: 'pan115:b',
          fileName: '某动画.mp4',
          kind: ScrapeKind.normal,
          code: '',
          status: 'scraped',
          updatedAtMs: _nowMs,
          meta: const ScrapedMeta(
            title: '某动画',
            coverUrl: 'https://img/t.jpg',
            mediaType: 'tv',
          ),
          category: '电视剧',
          fingerprint: 'pan115|pan115:b|某动画.mp4',
        ),
      );

      final result = await runner.invalidateMisjudgedAndRescrape();
      expect(result.deletedDefaultTv, 1);
      await runner.drainForTest();
      // 成人记录逐字未动、没有被重刮（适配器没再被叫）。
      expect(coded.calls, 1);
      expect((await store.get('pan115:a'))!.toJson(), adultBefore.toJson());
      // 电视剧记录被删后按新规重刮：无集号证据落未识别。
      final rescraped = await store.get('pan115:b');
      expect(rescraped, isNotNull);
      expect(rescraped!.category, '未识别');
    });
  });

  group('容器夹不出作品', () {
    test('分类词判定', () {
      expect(isContainerFolderName('全部'), isTrue);
      expect(isContainerFolderName('高清有码'), isTrue);
      expect(isContainerFolderName('未识别'), isTrue);
      expect(isContainerFolderName('电视剧'), isTrue);
      expect(isContainerFolderName('我的英雄学院 最终季'), isFalse);
      expect(isContainerFolderName('云深不知梦'), isFalse);
      expect(isContainerFolderName('SSIS-001'), isFalse);
    });

    test('scrapeOne 对分类词夹不刮不记（链根本不跑）', () async {
      final adapter = _TvAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'tmdb': adapter},
        store,
        chains: const {
          ScrapeKind.normal: ['tmdb'],
        },
      );
      for (final name in ['全部', '高清有码', '未识别']) {
        final record = await service.scrapeOne(
          ScrapeItemRef(
            key: 'f-$name',
            fileName: name,
            providerId: 'pan115',
            isFolder: true,
          ),
        );
        expect(record, isNull, reason: name);
      }
      expect(adapter.calls, 0);
      expect(await store.all(), isEmpty);
    });

    test('发现环节：只含子夹的夹不出记录、直含视频的夹才出', () async {
      final adapter = _CodedAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'javdb': adapter},
        store,
        chains: const {
          ScrapeKind.coded: ['javdb'],
        },
      );
      // 根：文件 SSIS-009 ＋ 夹「合集箱」(只含子夹) ＋ 子夹
      // 「SSIS-001合集」(直含 SSIS-001.mp4)。
      final pages = <String, ScrapeFolderPage>{
        '|1': ScrapeFolderPage(
          items: [
            ScrapeDiscoverItem(
              key: 'pan115:root-file',
              fileName: 'SSIS-009.mp4',
              isFolder: false,
            ),
            ScrapeDiscoverItem(
              key: 'pan115:box',
              fileName: '合集箱',
              isFolder: true,
              folderId: 'box',
            ),
          ],
          hasMore: false,
        ),
        'box|1': ScrapeFolderPage(
          items: [
            ScrapeDiscoverItem(
              key: 'pan115:inner',
              fileName: 'SSIS-001合集',
              isFolder: true,
              folderId: 'inner',
            ),
          ],
          hasMore: false,
        ),
        'inner|1': ScrapeFolderPage(
          items: [
            ScrapeDiscoverItem(
              key: 'pan115:inner-file',
              fileName: 'SSIS-001.mp4',
              isFolder: false,
            ),
          ],
          hasMore: false,
        ),
      };
      final runner = CloudScrapeAutoRunner.forTest(
        service: service,
        store: store,
        folderLister: (pid, folderId, page) async =>
            pages['$folderId|$page'] ??
            const ScrapeFolderPage(items: [], hasMore: false),
      );
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();
      final all = await store.all();
      expect(all.containsKey('pan115:box'), isFalse, reason: '容器夹不出记录');
      expect(all.containsKey('pan115:inner'), isTrue, reason: '直含视频的夹出记录');
      expect(all.containsKey('pan115:root-file'), isTrue);
      expect(all.containsKey('pan115:inner-file'), isTrue);
    });
  });

  group('类型要有证据', () {
    test('decideArchiveCategory：tv 无集号证据落未识别、有证据才电视剧', () {
      const meta = ScrapedMeta(
        title: '某剧',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'tv',
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        '未识别',
      );
      expect(
        decideArchiveCategory(
          kind: ScrapeKind.normal,
          meta: meta,
          hasEpisodeEvidence: true,
        ),
        '电视剧',
      );
    });

    test('decideArchiveCategory：源站 genres 优先于 tv 且逐字落', () {
      const meta = ScrapedMeta(
        title: '某动画',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'tv',
        genres: ['动画'],
      );
      // 2026-12-02 分类口径批：源站分类逐字落盘，不再改写
      // 成本地词 '动漫'（旧断言即改写形态）。
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        '动画',
      );
    });

    test('scrapeOne：文件名带集号才落电视剧，否则未识别', () async {
      final adapter = _TvAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'tmdb': adapter},
        store,
        chains: const {
          ScrapeKind.normal: ['tmdb'],
        },
      );
      final noEp = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'e1',
          fileName: '云深不知梦.mp4',
          providerId: 'pan115',
        ),
      );
      expect(noEp, isNotNull);
      expect(noEp!.category, '未识别');
      final withEp = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'e2',
          fileName: '云深不知梦 第3集.mp4',
          providerId: 'pan115',
        ),
      );
      expect(withEp, isNotNull);
      expect(withEp!.category, '电视剧');
    });

    test('文件夹直含集号文件：证据随 ref 带入落电视剧', () async {
      final adapter = _TvAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'tmdb': adapter},
        store,
        chains: const {
          ScrapeKind.normal: ['tmdb'],
        },
      );
      final record = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'fd1',
          fileName: '云深不知梦',
          providerId: 'pan115',
          isFolder: true,
          hasEpisodeEvidence: true,
        ),
      );
      expect(record, isNotNull);
      expect(record!.category, '电视剧');
    });
  });

  group('松散检索站相似度门槛', () {
    test('Bangumi：命中回填动画 genres；标题对不上不采信', () async {
      final http = _CannedHttp({
        'api.bgm.tv': {
          'list': [
            {
              'name_cn': '我的英雄学院',
              'name': 'My Hero Academia',
              'images': {'large': 'https://img/b.jpg'},
            },
          ],
        },
      });
      final adapter = BangumiAdapter(http);
      final hit = await adapter.fetch(
        const ScrapeQuery(
          rawName: '我的英雄学院 最终季',
          kind: ScrapeKind.normal,
          searchTitle: '我的英雄学院',
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.genres, ['动画']);
      expect(hit.mediaType, 'tv');

      final miss = await adapter.fetch(
        const ScrapeQuery(
          rawName: '高清有码',
          kind: ScrapeKind.normal,
          searchTitle: '高清有码',
        ),
      );
      expect(miss, isNull);
    });

    test('豆瓣：错配条目的年份/类型不落账；对得上才采信', () async {
      final http = _CannedHttp({
        'movie.douban.com': [
          {
            'title': '毫不相干的片子',
            'year': '2020',
            'type': 'tv',
            'img': 'https://img/d.jpg',
          },
          {
            'title': '云深不知梦',
            'year': '2024',
            'type': 'tv',
            'img': 'https://img/d2.jpg',
          },
        ],
      });
      final adapter = DoubanAdapter(http);
      final miss = await adapter.fetch(
        const ScrapeQuery(
          rawName: '高清有码',
          kind: ScrapeKind.normal,
          searchTitle: '高清有码',
        ),
      );
      expect(miss, isNull);
      final hit = await adapter.fetch(
        const ScrapeQuery(
          rawName: '云深不知梦',
          kind: ScrapeKind.normal,
          searchTitle: '云深不知梦',
        ),
      );
      expect(hit, isNotNull);
      expect(hit!.year, '2024');
    });

    test('scrapeTitleMatches 互含口径', () {
      expect(scrapeTitleMatches('我的英雄学院 最终季', '我的英雄学院'), isTrue);
      expect(scrapeTitleMatches('云深不知梦', '云深不知梦'), isTrue);
      expect(scrapeTitleMatches('毫不相干的片子', '高清有码'), isFalse);
    });
  });

  group('假年份', () {
    test('粘连数字不当年份、独立成词才认', () {
      expect(classifyFileName('某片2020.mp4').year, '');
      expect(classifyFileName('某片 2019.mp4').year, '2019');
      expect(classifyFileName('某片 (2019).mp4').year, '2019');
      expect(classifyFileName('高清有码').year, '');
    });
  });

  group('国产与自拍分型', () {
    test('分类：自拍关键词判自拍、国产关键词判国产、番号优先', () {
      expect(classifyFileName('推特网红自拍流出.mp4').kind, ScrapeKind.zipai);
      expect(classifyFileName('国产精品 某作品.mp4').kind, ScrapeKind.guochan);
      expect(classifyFileName('麻豆传媒 某作品.mp4').kind, ScrapeKind.guochan);
      // 有标准番号时番号证据更强，自拍词不抢分型。
      expect(classifyFileName('SSIS-001 自拍.mp4').kind, ScrapeKind.coded);
    });

    test('归档分类：自拍是一等分型、国产落国产成人', () {
      expect(decideArchiveCategory(kind: ScrapeKind.zipai), '自拍');
      expect(decideArchiveCategory(kind: ScrapeKind.guochan), '国产成人');
    });

    test('scrapeOne：自拍记录落自拍分类（不塞素人/未识别）', () async {
      final adapter = _TitleSearchAdapter(ScrapeKind.zipai);
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'cnmdb': adapter},
        store,
        chains: const {
          ScrapeKind.zipai: ['cnmdb'],
        },
      );
      final record = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'z1',
          fileName: '推特网红自拍.mp4',
          providerId: 'pan115',
        ),
      );
      expect(record, isNotNull);
      expect(record!.kind, ScrapeKind.zipai);
      expect(record.category, '自拍');
    });

    test('scrapeOne：国产无番号落国产成人（不落电视剧/未识别）', () async {
      final adapter = _TitleSearchAdapter(ScrapeKind.guochan);
      final store = ScrapeStore.inMemory();
      final service = _service(
        {'cnmdb': adapter},
        store,
        chains: const {
          ScrapeKind.guochan: ['cnmdb'],
        },
      );
      final record = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'g1',
          fileName: '国产精品 某作品.mp4',
          providerId: 'pan115',
        ),
      );
      expect(record, isNotNull);
      expect(record!.kind, ScrapeKind.guochan);
      expect(record.category, '国产成人');
    });
  });

  group('设置页手动入口', () {
    testWidgets('「清除刮错的记录并重新刮削」按钮在位', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        const MaterialApp(home: ScrapeSettingsPage()),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(
        const ValueKey('scrape-settings-clear-records'),
      );
      await tester.scrollUntilVisible(button, 200);
      expect(button, findsOneWidget);
      expect(find.text('清除刮错的记录并重新刮削'), findsOneWidget);
    });
  });
}

/// 按 host 回预置 JSON 的 HTTP 桩（适配器相似度门槛测试用）。
class _CannedHttp extends ScrapeHttp {
  _CannedHttp(this._byHost);

  final Map<String, Object?> _byHost;

  @override
  Future<Object?> getJson(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async => _byHost[uri.host];
}
