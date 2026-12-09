/// 全局搜索的网盘腿（纯逻辑）：在已刮成的刮削记录里按标题/
/// 番号找网盘资源。只读记录，不触发实时翻网盘目录、不动
/// 记录结构；命中口径——标题/原题/文件名含搜索词（大小写
/// 不敏感），或番号与搜索词按番号归一等价（全形键＋规范键
/// 集合比对，带序号前缀的番号与正番号互认），或搜索词是
/// 番号归一键的足够长前缀片段。
library;

import '../actress/actress_models.dart'
    show avCodeKeysOverlap, canonicalAvCodeKey;
import 'drive_media_wall.dart' show WallEntry;
import 'scrape_store.dart';

/// 一条记录能不能进网盘搜索结果：已刮成＋有元数据＋标题
/// 非空，且不在隐藏集合（虚拟集中的广告）里。封面不作门
/// 槛——没封面的结果卡走占位图，不因此把真资源藏掉。
bool driveSearchEligible(
  ScrapeRecord record, {
  required Set<String> hiddenKeys,
}) {
  final meta = record.meta;
  return record.scraped &&
      meta != null &&
      meta.title.isNotEmpty &&
      !hiddenKeys.contains(record.key);
}

/// 一条记录是否命中搜索词（标题/番号口径见文件头）。
bool driveRecordMatchesQuery(ScrapeRecord record, String query) {
  final q = query.trim();
  if (q.isEmpty) return false;
  final meta = record.meta;
  if (meta == null) return false;
  final lower = q.toLowerCase();
  if (meta.title.toLowerCase().contains(lower)) return true;
  if (meta.originalTitle.toLowerCase().contains(lower)) return true;
  if (record.fileName.toLowerCase().contains(lower)) return true;
  final code = record.code.isNotEmpty ? record.code : meta.code;
  if (code.isNotEmpty) {
    if (avCodeKeysOverlap(q, code)) return true;
    // 片段搜（如只输前半段番号）：归一键互含且长度够才算，
    // 太短的片段谁都含、不作数。
    final qKey = canonicalAvCodeKey(q);
    final cKey = canonicalAvCodeKey(code);
    if (qKey.length >= 4 && cKey.contains(qKey)) return true;
  }
  return false;
}

/// 在记录集里搜网盘资源：只收能进结果的、命中的，按更新
/// 时间倒序，上限 [limit] 条。
List<WallEntry> searchDriveRecords(
  Iterable<ScrapeRecord> records,
  String query, {
  required Set<String> hiddenKeys,
  int limit = 30,
}) {
  final entries = <WallEntry>[
    for (final record in records)
      if (driveSearchEligible(record, hiddenKeys: hiddenKeys) &&
          driveRecordMatchesQuery(record, query))
        WallEntry(record),
  ]..sort((a, b) => b.record.updatedAtMs.compareTo(a.record.updatedAtMs));
  return entries.take(limit).toList();
}
