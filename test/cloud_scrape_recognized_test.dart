// 网盘刮削认住口径专项（2026-12-05 同修批，与番茄线定版
// 对齐）：
// - 正记录不按龄过期：90 天前刮成的，服务层与后台队列都
//   不重跑（旧口径 168 小时一到整链重刮）；
// - 同番号复用同样认住不看年龄；
// - 被字段级失效标过期（updatedAtMs 归零）的正记录不算
//   认住、照常重取；
// - 负记录仍按短 TTL（60 分钟）：TTL 内不重试、过 TTL 重试；
// - 记录表无上限：放 1000 条一条不淘汰；
// - 首载单飞：并发 get/put 共用一条加载，存量不被冲掉。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/scrape_auto_runner.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';

class _CountingAdapter extends ScrapeAdapter {
  int calls = 0;

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/w800.jpg',
      overview: '简介',
      actresses: ['甲'],
      rating: 4.1,
    );
  }
}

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

CloudScrapeService _service(_CountingAdapter adapter, ScrapeStore store) {
  final settings = ScrapeSettings(
    siteEnabled: {'javdb': true},
    chains: {
      ScrapeKind.coded: ['javdb'],
    },
  );
  final engine = ScrapeEngine(
    http: _OfflineHttp(),
    settings: settings,
    adapters: {'javdb': adapter},
  );
  return CloudScrapeService(settings: settings, store: store, engine: engine);
}

int _ago(Duration d) =>
    DateTime.now().millisecondsSinceEpoch - d.inMilliseconds;

ScrapeRecord _record({
  required String key,
  required int updatedAtMs,
  String status = 'scraped',
  String fileName = 'SSIS-001.mp4',
  String code = 'SSIS-001',
  String fingerprint = '',
}) => ScrapeRecord(
  key: key,
  fileName: fileName,
  kind: ScrapeKind.coded,
  code: code,
  status: status,
  updatedAtMs: updatedAtMs,
  meta: status == 'scraped'
      ? const ScrapedMeta(title: '旧标题', coverUrl: 'https://img/old.jpg')
      : null,
  fingerprint: fingerprint,
);

const _item = ScrapeItemRef(
  key: 'k1',
  fileName: 'SSIS-001.mp4',
  providerId: 'pan115',
);

void main() {
  group('正记录认住（服务层）', () {
    test('90 天前刮成的正记录不重刮、直接回旧记录', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(
        _record(key: 'k1', updatedAtMs: _ago(const Duration(days: 90))),
      );
      final service = _service(adapter, store);
      final got = await service.scrapeOne(_item);
      expect(got, isNotNull);
      expect(got!.scraped, isTrue);
      expect(got.meta!.title, '旧标题');
      expect(adapter.calls, 0, reason: '正记录认住不看年龄，不许重跑链');
    });

    test('同番号 90 天前刮成的记录仍可跨条目复用', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(
        _record(key: 'other', updatedAtMs: _ago(const Duration(days: 90))),
      );
      final service = _service(adapter, store);
      const item2 = ScrapeItemRef(
        key: 'k2',
        fileName: '[FHD] SSIS-001 中文字幕.mp4',
        providerId: 'quark',
      );
      final got = await service.scrapeOne(item2);
      expect(got, isNotNull);
      expect(got!.scraped, isTrue);
      expect(adapter.calls, 0);
    });

    test('被标过期（updatedAtMs 归零）的正记录照常重取', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(_record(key: 'k1', updatedAtMs: 0));
      final service = _service(adapter, store);
      final got = await service.scrapeOne(_item);
      expect(got, isNotNull);
      expect(got!.scraped, isTrue);
      expect(got.meta!.title, '刮到的标题');
      expect(adapter.calls, 1, reason: '显式标过期的不算认住，必须重取');
    });
  });

  group('负记录短 TTL（服务层）', () {
    test('30 分钟前失败的负记录不重试', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(
        _record(
          key: 'k1',
          updatedAtMs: _ago(const Duration(minutes: 30)),
          status: 'failed',
        ),
      );
      final service = _service(adapter, store);
      final got = await service.scrapeOne(_item);
      expect(got, isNotNull);
      expect(got!.scraped, isFalse);
      expect(adapter.calls, 0);
    });

    test('2 小时前失败的负记录过 TTL 重试', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(
        _record(
          key: 'k1',
          updatedAtMs: _ago(const Duration(hours: 2)),
          status: 'failed',
        ),
      );
      final service = _service(adapter, store);
      final got = await service.scrapeOne(_item);
      expect(got, isNotNull);
      expect(got!.scraped, isTrue);
      expect(adapter.calls, 1);
    });
  });

  group('正记录认住（后台队列指纹筛）', () {
    test('指纹相同＋正记录 90 天前：不入队不重刮', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      await store.put(
        _record(
          key: 'k1',
          updatedAtMs: _ago(const Duration(days: 90)),
          fingerprint: 'pan115|k1|SSIS-001.mp4',
        ),
      );
      final settings = ScrapeSettings(
        siteEnabled: {'javdb': true},
        chains: {
          ScrapeKind.coded: ['javdb'],
        },
      );
      final engine = ScrapeEngine(
        http: _OfflineHttp(),
        settings: settings,
        adapters: {'javdb': adapter},
      );
      final service = CloudScrapeService(
        settings: settings,
        store: store,
        engine: engine,
      );
      final runner = CloudScrapeAutoRunner.forTest(
        service: service,
        store: store,
        backoffs: const [Duration.zero, Duration.zero],
      );
      await runner.offerDirectory('pan115', const [_item]);
      await runner.drainForTest();
      expect(runner.pendingCount, 0);
      expect(adapter.calls, 0, reason: '指纹没变＋正记录认住，不许因超龄重新入队');
    });
  });

  group('记录店（上限与首载）', () {
    test('放 1000 条正记录一条不淘汰', () async {
      final store = ScrapeStore.inMemory();
      for (var i = 0; i < 1000; i++) {
        await store.put(
          _record(
            key: 'k$i',
            updatedAtMs: _ago(const Duration(days: 90)),
            fileName: 'SSIS-${(i % 900 + 1).toString().padLeft(3, '0')}.mp4',
          ),
        );
      }
      final all = await store.all();
      expect(all.length, 1000);
      expect(all['k0'], isNotNull, reason: '最早放进去的记录不许被淘汰');
      expect(all['k999'], isNotNull);
    });

    test('首载单飞：并发 get/put 不丢存量、盘上两条齐', () async {
      final dir = await Directory.systemTemp.createTemp('scrape_store_test');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final path = '${dir.path}/store.json';
      final old = _record(
        key: 'old1',
        updatedAtMs: _ago(const Duration(days: 30)),
      );
      await File(path).writeAsString(
        jsonEncode({
          'generation': kScrapeRecordGeneration,
          'records': {'old1': old.toJson()},
        }),
      );
      final store = ScrapeStore.atPath(path);
      // 首载未完成时同时发 get 与 put：两边都必须等同一条
      // 加载走完，put 不许把未载完的半成品整表写回盘。
      final getFuture = store.get('old1');
      final putFuture = store.put(
        _record(key: 'new1', updatedAtMs: _ago(const Duration(minutes: 1))),
      );
      final got = await getFuture;
      await putFuture;
      expect(got, isNotNull, reason: '首载并发 get 不许在空表上误判未刮');
      expect(got!.key, 'old1');
      final all = await store.all();
      expect(all.keys, containsAll(['old1', 'new1']));
      final reopened = ScrapeStore.atPath(path);
      expect(
        (await reopened.all()).keys,
        containsAll(['old1', 'new1']),
        reason: '盘上存量不许被首载窗口的 put 冲掉',
      );
    });
  });
}
