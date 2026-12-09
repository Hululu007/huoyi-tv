/// 刮削结果落盘：按条目 id 存记录（元数据＋归档分类＋状态）。
/// 新鲜口径（2026-12-05 同修定版）：正记录不按龄过期、刮好
/// 即认住（见 [ScrapeRecord.isRecognizedPositive]）；只有负
/// 记录按设置 TTL 判新鲜、到期重试。记录表无条数上限、不
/// 淘汰。文件放应用文档目录；测试可注入内存版或指定路径。
///
/// 记录代次（2026-12-01 刮削重做批，用户 19:28 定版收窄）：
/// 落盘是信封格式 {generation, records}。代次与
/// [kScrapeRecordGeneration] 不一致（含旧版无信封的裸 map）
/// 时，加载即按误判类别失效（见 [applyScrapeInvalidation]）：
/// 只清刮错的——容器夹伪作品、无证据默认「电视剧」、瞎猜
/// 路径来的年份字段；刮好的成人记录（番号正路与国产/素
/// 人/自拍等关键词＋站点证据自洽的）逐字保留、指纹不动。
/// 代次判定优先于正/负缓存保鲜 TTL。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'filename_type.dart';
import 'scrape_models.dart';

class ScrapeRecord {
  const ScrapeRecord({
    required this.key,
    required this.fileName,
    required this.kind,
    required this.code,
    required this.status,
    required this.updatedAtMs,
    this.meta,
    this.category = '',
    this.fingerprint = '',
    this.folderId = '',
    this.folderPath = '',
  });

  /// 条目 id（网盘条目在源内的 id）。
  final String key;
  final String fileName;
  final ScrapeKind kind;
  final String code;

  /// 'scraped'（刮成）/ 'failed'（链跑完没刮成）。
  final String status;
  final int updatedAtMs;
  final ScrapedMeta? meta;

  /// 归档分类名（空＝未归类）。
  final String category;

  /// 文件指纹（后台自动队列写入：网盘id|条目id|文件名）。
  /// 指纹没变的条目增量跳过；老记录无指纹（空串）按新鲜度判。
  final String fingerprint;

  /// 文件当前所在文件夹 id 与全路径（自动整理的位置账：
  /// 刮成时按发现位置写、整理移动后按新位置改写）。老记录
  /// 无此二字段（空串）。移动不改文件 id 与文件名、指纹仍
  /// 有效，海报墙点卡凭 key 直达不依赖位置；位置只供「同
  /// 番号几份、各自在哪」的呈现与整理幂等判定。
  final String folderId;
  final String folderPath;

  ScrapeRecord withFingerprint(String value) => ScrapeRecord(
    key: key,
    fileName: fileName,
    kind: kind,
    code: code,
    status: status,
    updatedAtMs: updatedAtMs,
    meta: meta,
    category: category,
    fingerprint: value,
    folderId: folderId,
    folderPath: folderPath,
  );

  ScrapeRecord withLocation(String folderId, String folderPath) =>
      ScrapeRecord(
        key: key,
        fileName: fileName,
        kind: kind,
        code: code,
        status: status,
        updatedAtMs: updatedAtMs,
        meta: meta,
        category: category,
        fingerprint: fingerprint,
        folderId: folderId,
        folderPath: folderPath,
      );

  /// 换元数据并标过期（updatedAt 归零）：字段级失效用——
  /// 记录本体（标题/封面/分类）继续留在墙上，下轮发现时
  /// 因不再新鲜而按新规重取整条。
  ScrapeRecord withMetaStale(ScrapedMeta? newMeta) => ScrapeRecord(
    key: key,
    fileName: fileName,
    kind: kind,
    code: code,
    status: status,
    updatedAtMs: 0,
    meta: newMeta,
    category: category,
    fingerprint: fingerprint,
    folderId: folderId,
    folderPath: folderPath,
  );

  bool get scraped => status == 'scraped';

  bool isFreshNegative(Duration ttl) =>
      !scraped &&
      DateTime.now().millisecondsSinceEpoch - updatedAtMs <
          ttl.inMilliseconds;

  /// 刮好的认住判定（2026-12-05 网盘刮削同修定版，与番茄
  /// 线同口径）：正记录不按龄过期——刮成且未被显式标过期
  /// 就一直认。显式标过期只有一条路：字段级失效
  /// [withMetaStale] 把 updatedAtMs 归零。时间流逝本身不
  /// 再是重刮理由；正当重刮只剩指纹变（队列侧强制首跑）／
  /// 手动强刮／记录不存在三种。
  bool get isRecognizedPositive => scraped && updatedAtMs > 0;

  Map<String, dynamic> toJson() => {
    'key': key,
    'fileName': fileName,
    'kind': kind.name,
    'code': code,
    'status': status,
    'updatedAtMs': updatedAtMs,
    'meta': meta?.toJson(),
    'category': category,
    'fp': fingerprint,
    'fid': folderId,
    'fpath': folderPath,
  };

  factory ScrapeRecord.fromJson(Map<String, dynamic> json) {
    final meta = json['meta'];
    return ScrapeRecord(
      key: json['key']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      kind:
          ScrapeKind.values.asNameMap()[json['kind']?.toString()] ??
          ScrapeKind.unknown,
      code: json['code']?.toString() ?? '',
      status: json['status']?.toString() ?? 'failed',
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      meta: meta is Map<String, dynamic> ? ScrapedMeta.fromJson(meta) : null,
      category: json['category']?.toString() ?? '',
      fingerprint: json['fp']?.toString() ?? '',
      folderId: json['fid']?.toString() ?? '',
      folderPath: json['fpath']?.toString() ?? '',
    );
  }
}

/// 刮削记录当前代次。刮削口径大改（分类误判修复等）时递增：
/// 老代次记录按误判类别失效重刮（见 [applyScrapeInvalidation]），
/// 刮好的成人内容不许因代次切换被整体清掉（用户 19:28 定版）。
const int kScrapeRecordGeneration = 2;

/// 成人分型全集（失效策略的保留集）：番号形态正路，或国
/// 产/素人/自拍这类无标准番号、靠关键词＋站点证据自洽归
/// 类的，一律视为「刮好的」，代次切换与手动清理都不动。
const Set<ScrapeKind> scrapeAdultKinds = {
  ScrapeKind.coded,
  ScrapeKind.uncensored,
  ScrapeKind.fc2,
  ScrapeKind.amateur,
  ScrapeKind.zipai,
  ScrapeKind.cidJoined,
  ScrapeKind.guochan,
  ScrapeKind.western,
};

/// 一次按误判类别失效的结果计数。
class ScrapeInvalidationResult {
  const ScrapeInvalidationResult({
    this.kept = 0,
    this.deletedPseudoWorks = 0,
    this.deletedDefaultTv = 0,
    this.fieldCleansed = 0,
  });

  /// 保留的记录数（含字段清洗后保留的）。
  final int kept;

  /// 删除的容器/分类夹伪作品数（删掉不重刮成作品）。
  final int deletedPseudoWorks;

  /// 删除的无证据默认「电视剧」数（下轮发现按新规重刮）。
  final int deletedDefaultTv;

  /// 只清年份字段、本体保留并标过期重取的数。
  final int fieldCleansed;

  int get deleted => deletedPseudoWorks + deletedDefaultTv;
}

/// 按误判类别失效（纯函数，代次切换与手动入口共用同一判
/// 定，2026-12-01 用户 19:28/19:29 定版）：
/// 1. 文件名命中分类容器词的记录＝伪作品，直接删；
/// 2. 成人分型记录（[scrapeAdultKinds]，含国产无番号、自
///    拍）逐字保留，记录与指纹都不动；
/// 3. 普通影视里分类落「电视剧」且从文件名推不出季/集证
///    据的＝无证据默认电视剧，删记录进重刮队列（下轮按
///    新规重判：有集号证据才电视剧、动画归动漫）；
/// 4. 普通影视记录元数据标题与文件名对不上（错配条目被
///    落账）且带年份的，只清年份字段并标过期（updatedAt
///    归零，下轮发现按新规重取），记录本体保留。
/// 其余记录（失败负缓存、电影、动漫、有集号证据的电视
/// 剧等）原样保留。
(Map<String, ScrapeRecord>, ScrapeInvalidationResult) applyScrapeInvalidation(
  Map<String, ScrapeRecord> input,
) {
  final out = <String, ScrapeRecord>{};
  var kept = 0;
  var pseudo = 0;
  var defaultTv = 0;
  var cleansed = 0;
  for (final e in input.entries) {
    final record = e.value;
    if (isContainerFolderName(record.fileName)) {
      pseudo++;
      continue;
    }
    if (scrapeAdultKinds.contains(record.kind)) {
      out[e.key] = record;
      kept++;
      continue;
    }
    if (record.kind == ScrapeKind.normal) {
      if (record.category == '电视剧') {
        final q = classifyFileName(record.fileName);
        if (q.season == null && q.episode == null) {
          defaultTv++;
          continue;
        }
      }
      final meta = record.meta;
      if (meta != null && meta.year.isNotEmpty) {
        final q = classifyFileName(record.fileName);
        if (meta.title.isNotEmpty &&
            q.searchTitle.isNotEmpty &&
            !scrapeTitleMatches(meta.title, q.searchTitle)) {
          out[e.key] = record.withMetaStale(meta.copyWith(year: ''));
          cleansed++;
          kept++;
          continue;
        }
      }
    }
    out[e.key] = record;
    kept++;
  }
  return (
    out,
    ScrapeInvalidationResult(
      kept: kept,
      deletedPseudoWorks: pseudo,
      deletedDefaultTv: defaultTv,
      fieldCleansed: cleansed,
    ),
  );
}

class ScrapeStore {
  ScrapeStore._(this._file);

  final File? _file;
  final _records = <String, ScrapeRecord>{};
  bool _loaded = false;
  Future<void>? _loading;

  /// 内存版（测试用）。
  factory ScrapeStore.inMemory() => ScrapeStore._(null).._loaded = true;

  /// 指定文件路径（测试用）。
  factory ScrapeStore.atPath(String path) => ScrapeStore._(File(path));

  /// 应用内正式入口：文档目录 cloud_scrape_store.json。
  static Future<ScrapeStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final store = ScrapeStore._(File('${dir.path}/cloud_scrape_store.json'));
    await store._load();
    return store;
  }

  /// 首载单飞（2026-12-05 网盘刮削同修，与番茄线同口径）：
  /// 并发调用共用同一条加载 Future，载完才对外读写。旧写
  /// 法先置 _loaded 再异步读盘，首载窗口内的并发 get 会在
  /// 空表上误判未刮、put 会把半成品整表写回盘冲掉存量。
  Future<void> _load() {
    if (_loaded) return Future.value();
    return _loading ??= _doLoad();
  }

  Future<void> _doLoad() async {
    final file = _file;
    if (file == null) {
      _loaded = true;
      _loading = null;
      return;
    }
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          // 代次校验：当前代次的信封直接读；旧格式（裸 map、
          // 无 generation 键，视为代次 1）与异代次信封先全
          // 部读入，再按误判类别失效（刮好的成人内容保留），
          // 失效后的状态以当前代次信封落盘，升级只发生一次。
          int? generation;
          Map<String, dynamic>? rawRecords;
          if (decoded['records'] is Map<String, dynamic>) {
            generation = (decoded['generation'] as num?)?.toInt();
            rawRecords = decoded['records'] as Map<String, dynamic>;
          } else {
            generation = 1;
            rawRecords = decoded;
          }
          final parsed = <String, ScrapeRecord>{};
          for (final e in rawRecords.entries) {
            if (e.value is Map<String, dynamic>) {
              final record = ScrapeRecord.fromJson(
                e.value as Map<String, dynamic>,
              );
              if (record.key.isNotEmpty) parsed[record.key] = record;
            }
          }
          if (generation == kScrapeRecordGeneration) {
            _records.addAll(parsed);
          } else {
            final (survivors, _) = applyScrapeInvalidation(parsed);
            _records.addAll(survivors);
            await _save();
          }
        }
      }
    } catch (_) {
      // 存档损坏：当空库重跑，不挡刮削。
      _records.clear();
    }
    _loaded = true;
    _loading = null;
  }

  Future<ScrapeRecord?> get(String key) async {
    await _load();
    return _records[key];
  }

  /// 同番号已刮成的记录（跨文件夹复用，省一整条链）。
  Future<ScrapeRecord?> findScrapedByCode(String code) async {
    await _load();
    if (code.isEmpty) return null;
    final wanted = code.toUpperCase();
    for (final record in _records.values) {
      if (record.scraped && record.code.toUpperCase() == wanted) {
        return record;
      }
    }
    return null;
  }

  Future<void> put(ScrapeRecord record) async {
    await _load();
    _records[record.key] = record;
    await _save();
  }

  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'generation': kScrapeRecordGeneration,
          'records': {
            for (final e in _records.entries) e.key: e.value.toJson(),
          },
        }),
      );
    } catch (_) {
      // 落盘失败不挡界面（下次重刮）。
    }
  }

  /// 清空全部记录（指纹随记录一并清）并落盘成当前代次的空
  /// 信封。底层原语：手动入口已改走 [invalidateMisjudged]
  /// 的按误判类别口径，不再全清（用户 19:28 定版）。
  Future<void> clearAll() async {
    await _load();
    _records.clear();
    await _save();
  }

  /// 按误判类别失效当前全部记录并落盘（判定见
  /// [applyScrapeInvalidation]）：刮好的成人内容逐字保留；
  /// 被删记录下轮发现时按新规重刮；字段清洗的记录标过期
  /// 重取。只动本地记录文件，绝不碰网盘里的任何媒体文件。
  Future<ScrapeInvalidationResult> invalidateMisjudged() async {
    await _load();
    final (survivors, result) = applyScrapeInvalidation(
      Map<String, ScrapeRecord>.of(_records),
    );
    _records
      ..clear()
      ..addAll(survivors);
    await _save();
    return result;
  }

  /// 全部记录（设置页/筛选行用）。
  Future<Map<String, ScrapeRecord>> all() async {
    await _load();
    return Map.unmodifiable(_records);
  }
}
