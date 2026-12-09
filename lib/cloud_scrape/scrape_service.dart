/// 网盘刮削服务：后台增量队列（不挡浏览/播放）、结果落盘、
/// 刮后归档规划、单条手动重刮。界面只跟它打交道。
library;

import 'dart:async';

import 'filename_type.dart';
import 'scrape_archive.dart';
import 'scrape_engine.dart';
import 'scrape_http.dart';
import 'scrape_models.dart';
import 'scrape_settings.dart';
import 'scrape_store.dart';

/// 一个待刮条目（界面条目的最小投影）。
class ScrapeItemRef {
  const ScrapeItemRef({
    required this.key,
    required this.fileName,
    required this.providerId,
    this.isFolder = false,
    this.folderId = '',
    this.folderName = '',
    this.folderPath = '',
    this.hasEpisodeEvidence = false,
  });

  /// 条目 id（与 Drama.id 对齐）。
  final String key;
  final String fileName;

  /// 网盘 provider id（pan115/quark/baidu/aliyun/yun139，可空）。
  final String providerId;

  /// 是文件夹行（文件夹不参与未识别广告处置）。
  final bool isFolder;

  /// 所在文件夹 id（发现环节按页带入；屏内喂入可空）。
  /// 只作移动日志的原位置记账用。
  final String folderId;

  /// 所在文件夹名与全路径（发现游走带入；屏内喂入可空）。
  /// 自动整理判「已在女优专辑内」与记录位置账用；全路径
  /// 形如 /媒体库/三上悠亚，根目录为 /。
  final String folderName;
  final String folderPath;

  /// 剧集证据：本条目（文件夹）直含带集号的文件。发现环节
  /// 观察目录内容后带入；分类判定据此才许把 'tv' 元数据落
  /// 「电视剧」，无证据不许默认（2026-12-01 刮削重做批）。
  final bool hasEpisodeEvidence;
}

class CloudScrapeService {
  CloudScrapeService({
    required this.settings,
    required this.store,
    ScrapeEngine? engine,
    this.planner = const ArchivePlanner(),
    this.mover,
  }) : engine =
           engine ??
           ScrapeEngine(
             http: ScrapeHttp(
               minIntervals: {
                 for (final host in ['apidd.spthgb.com', 'api.thejavdb.net'])
                   host: Duration(milliseconds: settings.hostMinIntervalMs),
               },
             ),
             settings: settings,
           );

  final ScrapeSettings settings;
  final ScrapeStore store;
  final ScrapeEngine engine;
  final ArchivePlanner planner;
  final ArchiveMover? mover;

  /// 应用内正式入口：读设置档＋打开落盘库。[mover] 是归档的
  /// 真实移动执行器（网盘引擎在 AppRepository 那边，由界面层
  /// 转手进来）；不传则归档只走虚拟分类。
  static Future<CloudScrapeService> create({ArchiveMover? mover}) async {
    final settings = await ScrapeSettingsStore.load();
    final store = await ScrapeStore.open();
    return CloudScrapeService(settings: settings, store: store, mover: mover);
  }

  final _queue = <ScrapeItemRef>[];
  final _inFlight = <String>{};
  var _workers = 0;
  void Function(ScrapeRecord record)? _onRecord;

  /// 后台增量刮：一批条目入队，工人按设置并发慢慢跑；已在
  /// 队列/在途的同 id 条目不重复入队。结果逐条回调。
  void enqueue(
    Iterable<ScrapeItemRef> items, {
    required void Function(ScrapeRecord record) onRecord,
  }) {
    _onRecord = onRecord;
    for (final item in items) {
      if (_inFlight.contains(item.key)) continue;
      if (_queue.any((q) => q.key == item.key)) continue;
      _queue.add(item);
    }
    _pump();
  }

  void _pump() {
    while (_workers < settings.concurrency && _queue.isNotEmpty) {
      final item = _queue.removeAt(0);
      _workers++;
      _inFlight.add(item.key);
      unawaited(
        scrapeOne(item)
            .then((record) {
              if (record != null) _onRecord?.call(record);
            })
            .whenComplete(() {
              _workers--;
              _inFlight.remove(item.key);
              _pump();
            }),
      );
    }
  }

  /// 手动重刮：绕过缓存强制跑链。
  Future<ScrapeRecord?> rescrape(ScrapeItemRef item) =>
      scrapeOne(item, force: true);

  /// 刮一条：缓存新鲜直接回记录；否则分类→跑链→归档规划→
  /// 落盘。分型未识别不刮不记。
  Future<ScrapeRecord?> scrapeOne(
    ScrapeItemRef item, {
    bool force = false,
  }) async {
    // 容器/分类夹不当作品：夹名就是分类词的文件夹只是装
    // 东西的容器，刮成作品记录就是误判源头（截图实证
    // 「全部」「高清有码」成卡）。不刮、不记、不归档。
    if (item.isFolder && isContainerFolderName(item.fileName)) {
      return null;
    }
    final query = classifyFileName(item.fileName);
    if (query.kind == ScrapeKind.unknown) return null;

    if (!force) {
      final existing = await store.get(item.key);
      if (existing != null) {
        // 正记录认住不看年龄（2026-12-05 同修定版）：刮好
        // 的只剩指纹变／手动强刮／记录不存在才重刮；被字段
        // 级失效标过期（updatedAtMs 归零）的不在此列、照常
        // 重取。负记录仍按短 TTL 到期重试。
        if (existing.isRecognizedPositive) {
          return existing;
        }
        if (existing.isFreshNegative(
          Duration(minutes: settings.negativeCacheTtlMinutes),
        )) {
          return existing;
        }
      }
      // 同番号复用：别的条目已刮成的同番号结果直接套用
      // （同样认住不看年龄，标过期的不套用）。
      if (query.hasCode) {
        final byCode = await store.findScrapedByCode(query.code);
        if (byCode != null && byCode.isRecognizedPositive) {
          final record = ScrapeRecord(
            key: item.key,
            fileName: item.fileName,
            kind: query.kind,
            code: query.code,
            status: 'scraped',
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            meta: byCode.meta,
            category: _planCategory(item, query, byCode.meta),
            folderId: item.folderId,
            folderPath: item.folderPath,
          );
          await store.put(record);
          return record;
        }
      }
    }

    final meta = await engine.scrape(query);
    final record = ScrapeRecord(
      key: item.key,
      fileName: item.fileName,
      kind: query.kind,
      code: query.code,
      status: meta != null && meta.complete ? 'scraped' : 'failed',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      meta: meta,
      category: _planCategory(item, query, meta),
      folderId: item.folderId,
      folderPath: item.folderPath,
    );
    await _maybeRealArchive(item, query, meta);
    await store.put(record);
    return record;
  }

  /// 剧集证据：查询自带季/集号，或条目（文件夹）直含集号
  /// 文件（发现环节带入）。分类与归档共用同一口径。
  bool _episodeEvidence(ScrapeItemRef item, ScrapeQuery query) =>
      item.hasEpisodeEvidence ||
      query.season != null ||
      query.episode != null;

  String _planCategory(
    ScrapeItemRef item,
    ScrapeQuery query,
    ScrapedMeta? meta,
  ) {
    // 记录分类是刮削事实（源站优先，见 decideArchiveCategory），
    // 与归档启用集解耦：旧实现经 planner 出分类，分类不在预
    // 置启用集（本地 13 词）里就整条吞掉——源站分类是开放词
    // 表，天然进不了预置集，落盘分类因此永远只剩本地词。
    // 启用集今后只管「往哪个文件夹真实移动」（_maybeRealArchive
    // 仍走 planner 把关）；归档模式关时不落分类，维持旧口径。
    if (settings.archiveMode == ArchiveMode.off) return '';
    return decideArchiveCategory(
      kind: query.kind,
      meta: meta,
      hasEpisodeEvidence: _episodeEvidence(item, query),
    );
  }

  /// 真实归档执行：规划为 real 且有执行器才动网盘文件；执行
  /// 器缺失/失败都静默降级为虚拟分类（分类已记在记录里）。
  Future<void> _maybeRealArchive(
    ScrapeItemRef item,
    ScrapeQuery query,
    ScrapedMeta? meta,
  ) async {
    final action = planner.plan(
      providerId: item.providerId,
      kind: query.kind,
      meta: meta,
      settings: settings,
      hasEpisodeEvidence: _episodeEvidence(item, query),
    );
    if (action.type != ArchiveActionType.real) return;
    final mover = this.mover;
    if (mover == null) return;
    try {
      await mover.moveToCategory(
        providerId: item.providerId,
        itemKey: item.key,
        category: action.category,
      );
    } catch (_) {
      // 移动失败：保留虚拟分类，不报错到界面。
    }
  }
}
