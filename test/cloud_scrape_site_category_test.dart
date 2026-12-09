import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:moyi/cloud_scrape/adapters.dart';
import 'package:moyi/cloud_scrape/adapters_generic.dart';
import 'package:moyi/cloud_scrape/drive_media_wall.dart';
import 'package:moyi/cloud_scrape/scrape_archive.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/cloud_scrape/site_declarations.dart' show kindLabel;
import 'package:moyi/tmdb/tmdb_config.dart';
import 'package:moyi/tmdb/tmdb_metadata.dart';
import 'package:moyi/tmdb/tmdb_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 离线 HTTP 桩：按网址回夹具页，其余回空；封面探测恒收。
class _FixtureHttp extends ScrapeHttp {
  _FixtureHttp(this.pages);

  final Map<String, String> pages;

  @override
  Future<bool> acceptCover(String url, {required int minWidth}) async => true;

  @override
  Future<String?> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    for (final e in pages.entries) {
      if (uri.toString().contains(e.key)) return e.value;
    }
    return null;
  }
}

class _GenreAdapter extends ScrapeAdapter {
  _GenreAdapter(this._meta, {this.adapterId = 'javdb', this.adapterKinds});

  final ScrapedMeta _meta;
  final String adapterId;
  final Set<ScrapeKind>? adapterKinds;

  @override
  String get id => adapterId;

  @override
  Set<ScrapeKind> get kinds => adapterKinds ?? {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async => _meta;
}

CloudScrapeService _service(ScrapeAdapter adapter, ScrapeSettings settings) {
  final engine = ScrapeEngine(
    http: _FixtureHttp(const {}),
    settings: settings,
    adapters: {adapter.id: adapter},
  );
  return CloudScrapeService(
    settings: settings,
    store: ScrapeStore.inMemory(),
    engine: engine,
  );
}

ScrapeSettings _settings({ArchiveMode mode = ArchiveMode.virtualOnly}) =>
    ScrapeSettings(
      archiveMode: mode,
      siteEnabled: {'javdb': true},
      chains: {
        ScrapeKind.coded: ['javdb'],
      },
    );

WallEntry _entry({
  required String key,
  required ScrapeKind kind,
  List<String> genres = const [],
  Map<String, String> fieldSources = const {},
}) => WallEntry(
  ScrapeRecord(
    key: key,
    fileName: key,
    kind: kind,
    code: '',
    status: 'scraped',
    updatedAtMs: 100,
    meta: ScrapedMeta(
      title: '作品$key',
      coverUrl: 'https://img.example/$key.jpg',
      genres: genres,
      fieldSources: fieldSources,
    ),
  ),
);

void main() {
  group('分类判定：源站优先（decideArchiveCategory）', () {
    test('成人：源站分类逐字落盘，不落本地分型词', () {
      const meta = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        genres: ['巨乳', '中文字幕'],
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.coded, meta: meta),
        '巨乳',
      );
    });

    test('普通：源站分类逐字落盘，不落 mediaType 词', () {
      const meta = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'movie',
        genres: ['动作', '剧情'],
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        '动作',
      );
    });

    test('源站分类不被本地词表改写（Documentary 不变纪录片）', () {
      const meta = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'movie',
        genres: ['Documentary'],
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        'Documentary',
      );
    });

    test('源站首项为空白时跳到下一项', () {
      const meta = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        genres: ['  ', '剧情'],
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        '剧情',
      );
    });

    test('源站没给分类才落本地推断补缺', () {
      const empty = ScrapedMeta(title: 'T', coverUrl: 'https://img/x.jpg');
      expect(decideArchiveCategory(kind: ScrapeKind.coded, meta: empty), '有码');
      expect(decideArchiveCategory(kind: ScrapeKind.zipai, meta: empty), '自拍');
      const tv = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'tv',
      );
      expect(decideArchiveCategory(kind: ScrapeKind.normal, meta: tv), '未识别');
      expect(
        decideArchiveCategory(
          kind: ScrapeKind.normal,
          meta: tv,
          hasEpisodeEvidence: true,
        ),
        '电视剧',
      );
    });
  });

  group('适配器带回源站分类', () {
    test('DMM：详情页ジャンル栏拆名带回，下一个栏位名不混入', () async {
      final http = _FixtureHttp({
        'dmm.co.jp': '''
<html><head>
<meta property="og:title" content="SSIS-001 テスト">
<meta property="og:description" content="简介">
</head><body>
メーカー： S1 ジャンル： 巨乳 中出し 単体作品 収録時間： 120分 発売日： 2024-01-01
</body></html>''',
      });
      final meta = await DmmAdapter(http).fetch(
        const ScrapeQuery(
          rawName: 'SSIS-001.mp4',
          kind: ScrapeKind.coded,
          code: 'SSIS-001',
          cid: 'ssis00001',
        ),
      );
      expect(meta, isNotNull);
      expect(meta!.genres, ['巨乳', '中出し', '単体作品']);
    });

    test('通用规格站：详情页类别栏带回', () async {
      final http = _FixtureHttp({
        'javbus.com': '''
<html><head>
<meta property="og:title" content="ABC-123 标题">
<meta property="og:image" content="https://img.example/c.jpg">
</head><body>类别：剧情 悬疑 犯罪 制作商：某厂</body></html>''',
      });
      final meta = await GenericSiteAdapter(
        genericSpecs['javbus']!,
        http,
      ).fetch(
        const ScrapeQuery(
          rawName: 'ABC-123.mp4',
          kind: ScrapeKind.coded,
          code: 'ABC-123',
        ),
      );
      expect(meta, isNotNull);
      expect(meta!.genres, ['剧情', '悬疑', '犯罪']);
    });

    test('通用规格站：JSON-LD genre 带回', () async {
      final http = _FixtureHttp({
        'javbus.com': '''
<html><head>
<meta property="og:title" content="ABC-123 标题">
<meta property="og:image" content="https://img.example/c.jpg">
<script type="application/ld+json">{"@type":"Movie","name":"标题","genre":["动作","科幻"]}</script>
</head><body></body></html>''',
      });
      final meta = await GenericSiteAdapter(
        genericSpecs['javbus']!,
        http,
      ).fetch(
        const ScrapeQuery(
          rawName: 'ABC-123.mp4',
          kind: ScrapeKind.coded,
          code: 'ABC-123',
        ),
      );
      expect(meta, isNotNull);
      expect(meta!.genres, ['动作', '科幻']);
    });

    // 注（2026-12-02 续批）：TMDB genres 字段保留解析仅为元数据
    // 保留/展示，用户令其不进分类判定——判定侧口径见文末
    // 「TMDB 分类不作数」组，本例断言（解析＋往返）不变。
    test('TMDB 元数据：详情 genres 解析＋序列化往返不丢', () {
      const base = TmdbMetadata(
        tmdbId: 42,
        mediaType: 'movie',
        title: '片名',
      );
      final detailed = base.withDetail({
        'genres': [
          {'id': 28, 'name': '动作'},
          {'id': 18, 'name': '剧情'},
        ],
        'credits': {'cast': []},
        'images': {'backdrops': []},
      });
      expect(detailed.genres, ['动作', '剧情']);
      final restored = TmdbMetadata.fromJson(detailed.toJson());
      expect(restored.genres, ['动作', '剧情']);
    });

    // 注（2026-12-02 续批）：本例只钉「料透传保留」——经引擎合并
    // 后留痕记 'tmdb'，分类判定整组跳过（见文末钉死组）；适配器
    // 层断言不变。
    test('TMDB 适配器：无 key 档 TVMaze 的 genres 透传到刮削元数据', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = http_testing.MockClient((request) async {
        if (request.url.host.contains('tvmaze')) {
          return http.Response(
            jsonEncode([
              {
                'show': {
                  'name': 'Test Show',
                  'premiered': '2020-01-01',
                  'summary': '<p>sum</p>',
                  'image': {'original': 'https://img.example/t.jpg'},
                  'genres': ['Drama', 'Science-Fiction'],
                  'rating': {'average': 8.1},
                  'runtime': 60,
                },
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('[]', 404);
      });
      final service = TmdbService(
        client: client,
        prefsProvider: () async => prefs,
      );
      final adapter = TmdbAdapter(
        service: service,
        config: const TmdbConfig(),
      );
      final meta = await adapter.fetch(
        const ScrapeQuery(
          rawName: 'Test Show',
          kind: ScrapeKind.normal,
          searchTitle: 'Test Show',
          year: '2020',
        ),
      );
      expect(meta, isNotNull);
      expect(meta!.genres, ['Drama', 'Science-Fiction']);
    });
  });

  group('引擎合并：genres 按字段优先级取源站结果', () {
    test('优先级站的分类胜出且留痕', () {
      final merged = mergeByPriority(
        {
          'javdb': const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/1.jpg',
            genres: ['巨乳', '中文字幕'],
          ),
          'tmdb': const ScrapedMeta(
            title: 'T2',
            coverUrl: 'https://img/2.jpg',
            genres: ['剧情'],
          ),
        },
        {
          'genres': ['javdb'],
        },
        ['javdb', 'tmdb'],
        code: 'SSIS-001',
      );
      expect(merged.genres, ['巨乳', '中文字幕']);
      expect(merged.fieldSources['genres'], 'javdb');
    });
  });

  group('服务落盘：记录分类＝源站分类', () {
    const item = ScrapeItemRef(
      key: 'k1',
      fileName: 'SSIS-001.mp4',
      providerId: 'pan115',
    );

    test('源站分类不在预置启用集里也照样落盘（拆落盘门）', () async {
      final service = _service(
        _GenreAdapter(
          const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/x.jpg',
            overview: '简介',
            actresses: ['甲'],
            rating: 4.0,
            genres: ['巨乳', '中文字幕'],
          ),
        ),
        _settings(),
      );
      final record = await service.scrapeOne(item);
      expect(record, isNotNull);
      expect(record!.category, '巨乳');
      expect(record.meta!.genres, ['巨乳', '中文字幕']);
    });

    test('归档模式关：不落分类（旧口径保留）', () async {
      final service = _service(
        _GenreAdapter(
          const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/x.jpg',
            genres: ['巨乳'],
          ),
        ),
        _settings(mode: ArchiveMode.off),
      );
      final record = await service.scrapeOne(item);
      expect(record, isNotNull);
      expect(record!.category, '');
    });
  });

  group('墙面分组：源站分类优先', () {
    test('带源站分类按源站名成组、没带按分型成组，组序口径钉死', () {
      final groups = groupWallEntries([
        _entry(key: 'a', kind: ScrapeKind.coded, genres: ['巨乳']),
        _entry(key: 'b', kind: ScrapeKind.coded),
        _entry(key: 'c', kind: ScrapeKind.guochan),
        _entry(key: 'd', kind: ScrapeKind.normal, genres: ['动作']),
        _entry(key: 'e', kind: ScrapeKind.coded, genres: ['巨乳']),
      ]);
      expect(groups.map((g) => g.$1), ['国产', '有码', '巨乳', '动作']);
      expect(groups[2].$2.map((e) => e.record.key), ['a', 'e']);
    });

    test('条目分类名：源站优先、缺则分型名', () {
      expect(
        _entry(key: 'a', kind: ScrapeKind.coded, genres: ['巨乳']).categoryLabel,
        '巨乳',
      );
      expect(_entry(key: 'b', kind: ScrapeKind.coded).categoryLabel, '有码');
    });
  });

  group('TMDB 分类不作数（2026-12-02 用户令「我不按tmdb分类来」）', () {
    ScrapedMeta tmdbMeta({
      required String mediaType,
      required List<String> genres,
    }) => ScrapedMeta(
      title: 'T',
      coverUrl: 'https://img/x.jpg',
      mediaType: mediaType,
      genres: genres,
      fieldSources: const {'genres': 'tmdb'},
    );

    test('TMDB-only 带 genres：落盘分类走本地补缺，逐字不用 TMDB 分类', () {
      final movie = tmdbMeta(mediaType: 'movie', genres: ['剧情', '动作']);
      final result = decideArchiveCategory(
        kind: ScrapeKind.normal,
        meta: movie,
      );
      expect(result, '电影');
      expect(result, isNot('剧情'));
      final tv = tmdbMeta(mediaType: 'tv', genres: ['剧情']);
      expect(decideArchiveCategory(kind: ScrapeKind.normal, meta: tv), '未识别');
      expect(
        decideArchiveCategory(
          kind: ScrapeKind.normal,
          meta: tv,
          hasEpisodeEvidence: true,
        ),
        '电视剧',
      );
    });

    test('TMDB genres 不许经补缺关键词匹配变相落分类（Animation 不落动漫）', () {
      final meta = tmdbMeta(mediaType: 'movie', genres: ['Animation']);
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: meta),
        '电影',
      );
    });

    test('同一份 genres：来源是其他源站就逐字用，来源是 TMDB 就不用', () {
      const genres = ['剧情'];
      final fromTvmaze = ScrapedMeta(
        title: 'T',
        coverUrl: 'https://img/x.jpg',
        mediaType: 'movie',
        genres: genres,
        fieldSources: const {'genres': 'tvmaze'},
      );
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: fromTvmaze),
        '剧情',
      );
      final fromTmdb = tmdbMeta(mediaType: 'movie', genres: genres);
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: fromTmdb),
        '电影',
      );
    });

    test('引擎合并：TMDB 与其他源站同时有分类，合并取其他源站的就用它', () {
      final merged = mergeByPriority(
        {
          'tmdb': const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/1.jpg',
            mediaType: 'tv',
            genres: ['剧情'],
          ),
          'tvmaze': const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/2.jpg',
            mediaType: 'tv',
            genres: ['Drama', 'Crime'],
          ),
        },
        {
          'genres': ['tvmaze', 'tmdb'],
        },
        ['tmdb', 'tvmaze'],
        code: '',
      );
      expect(merged.genres, ['Drama', 'Crime']);
      expect(merged.fieldSources['genres'], 'tvmaze');
      expect(
        decideArchiveCategory(kind: ScrapeKind.normal, meta: merged),
        'Drama',
      );
    });

    test('引擎合并：只有 TMDB 一家时留痕记 tmdb，判定走补缺', () {
      final merged = mergeByPriority(
        {
          'tmdb': const ScrapedMeta(
            title: 'T',
            coverUrl: 'https://img/1.jpg',
            mediaType: 'tv',
            genres: ['Drama', 'Crime'],
          ),
        },
        const {},
        ['tmdb'],
        code: '',
      );
      expect(merged.fieldSources['genres'], 'tmdb');
      expect(
        decideArchiveCategory(
          kind: ScrapeKind.normal,
          meta: merged,
          hasEpisodeEvidence: true,
        ),
        '电视剧',
      );
    });

    test('服务落盘：TMDB-only 命中带 genres，记录分类是本地补缺、料本身保留', () async {
      final adapter = _GenreAdapter(
        const ScrapedMeta(
          title: 'Test Film',
          coverUrl: 'https://img/x.jpg',
          overview: '简介',
          mediaType: 'movie',
          genres: ['剧情', '动作'],
        ),
        adapterId: 'tmdb',
        adapterKinds: {ScrapeKind.normal},
      );
      final settings = ScrapeSettings(
        archiveMode: ArchiveMode.virtualOnly,
        siteEnabled: {'tmdb': true},
        chains: {
          ScrapeKind.normal: ['tmdb'],
        },
      );
      final service = _service(adapter, settings);
      final record = await service.scrapeOne(
        const ScrapeItemRef(
          key: 'k9',
          fileName: 'Test Film 2021.mp4',
          providerId: 'pan115',
        ),
      );
      expect(record, isNotNull);
      expect(record!.kind, ScrapeKind.normal);
      expect(record.category, '电影');
      expect(record.category, isNot('剧情'));
      // TMDB 的 genres 料本身保留在记录里（展示可用），只是不喂分类。
      expect(record.meta!.genres, ['剧情', '动作']);
      expect(record.meta!.fieldSources['genres'], 'tmdb');
    });

    test('墙面分组：TMDB 来源的分类不成组，按分型名归组', () {
      final tmdbEntry = _entry(
        key: 't1',
        kind: ScrapeKind.normal,
        genres: ['Drama'],
        fieldSources: const {'genres': 'tmdb'},
      );
      expect(tmdbEntry.siteCategory, '');
      expect(tmdbEntry.categoryLabel, kindLabel(ScrapeKind.normal));
      final groups = groupWallEntries([
        tmdbEntry,
        _entry(key: 't2', kind: ScrapeKind.normal),
      ]);
      expect(groups.map((g) => g.$1), [kindLabel(ScrapeKind.normal)]);
      expect(groups.single.$2.map((e) => e.record.key), ['t1', 't2']);
    });
  });
}
