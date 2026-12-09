/// 网盘媒体库海报墙（呈现层）：把刮削记录（[ScrapeStore]）组织
/// 成媒体库式墙面——顶部大图轮播、「媒体库」分型分组卡、「最
/// 近更新」海报流。只呈现记录里真有的字段：评分 0（没刮到）
/// 不显角标、没封面不上海报，绝不编造。
///
/// 2026-12-01 改版：主要内容行改横版 16:9 卡（横版图优先、
/// 评分角标、标题年份在卡下）；段式尾部加「国家」「年代」
/// 两段（按记录字段推导，只出有内容的组、计数为真数）。
///
/// 点卡分发不在本文件：墙面只把 [WallEntry] 交回宿主屏，由宿
/// 主按文件夹点卡同一条路分发（见 multimedia_screen）。
library;

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../actress/actress_avatar.dart';
import '../core_bridge.dart';
import '../models.dart';
import '../resume_playback.dart';
import 'drive_actress_index.dart';
import 'scrape_ad_disposal.dart' show adCollectionName;
import 'scrape_models.dart';
import 'scrape_store.dart';
import 'site_declarations.dart' show kindLabel;

/// 墙面一条：一条刮成记录的展示投影，字段全部来自记录本身。
class WallEntry {
  WallEntry(this.record);

  final ScrapeRecord record;

  ScrapedMeta get meta => record.meta!;

  ScrapeKind get kind => record.kind;

  /// 所属网盘 id：指纹首段（网盘id|条目id|文件名）最准，老记录
  /// 无指纹时按条目 id 的 `<网盘>:` 前缀还原。
  String get providerId {
    final fingerprint = record.fingerprint;
    if (fingerprint.isNotEmpty) {
      final first = fingerprint.split('|').first;
      if (first.isNotEmpty) return first;
    }
    final key = record.key;
    final idx = key.indexOf(':');
    return idx < 0 ? '' : key.substring(0, idx);
  }

  String get title => meta.title;

  String get cover => meta.coverUrl;

  /// 大图：有 fanart 用 fanart，否则用封面。
  String get backdrop =>
      meta.fanartUrl.isNotEmpty ? meta.fanartUrl : meta.coverUrl;

  /// 横版卡用图（取图口径）：记录里的图只有三档——fanartUrl
  /// （横版大图）＞ stills 剧照（横版）＞ coverUrl（竖海报）。
  /// 横版卡优先取最大的横版图，没有横版图才落竖海报由卡面
  /// 居中裁切，不拉伸不变形。
  String get landscapeImage {
    if (meta.fanartUrl.isNotEmpty) return meta.fanartUrl;
    for (final still in meta.stills) {
      if (still.isNotEmpty) return still;
    }
    return meta.coverUrl;
  }

  /// 评分（0＝没刮到，界面不显角标）。
  double get rating => meta.rating;

  String get year {
    if (meta.year.isNotEmpty) return meta.year;
    final date = meta.releaseDate;
    return date.length >= 4 ? date.substring(0, 4) : '';
  }

  /// 源站分类名：源站给了分类（meta.categoryGenres 首项）
  /// 就逐字用它，没有才回空。已落盘的旧记录同样现算，不用
  /// 迁移。走 categoryGenres 而非 genres：TMDB 来源的分类
  /// 不作数（2026-12-02 用户令「我不按tmdb分类来」），与落
  /// 盘分类判定同一处收口（见 ScrapedMeta.categoryGenres）。
  String get siteCategory {
    for (final name in meta.categoryGenres) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }

  /// 分组分类名：源站分类优先（2026-12-02 用户令：分类按
  /// 刮削网站的来），源站没给才用本地分型中文名补缺。
  String get categoryLabel =>
      siteCategory.isNotEmpty ? siteCategory : kindLabel(kind);

  /// 类型词：普通影视用媒体类型，其余用分型中文名（现行口径）。
  String get typeLabel {
    if (meta.mediaType == 'tv') return '剧集';
    if (meta.mediaType == 'movie') return '电影';
    return kindLabel(kind);
  }

  /// 大图下方的「年份 · 类型 · 类别」行（空段自动略过）。
  String get heroLine => [
    if (year.isNotEmpty) year,
    typeLabel,
    ...meta.genres.take(2),
  ].join(' · ');

  /// 海报卡展示用 Drama（只供渲染；分发不走这个对象）。
  Drama displayDrama() => Drama(
    id: record.key,
    source: 'cloud:$providerId',
    title: title,
    description: meta.overview,
    cover: cover,
    kind: 'video',
  );

  /// 海报卡副标题：年份 · 类型。
  String get subtitle =>
      [if (year.isNotEmpty) year, typeLabel].join(' · ');
}

/// 一条记录能不能上墙：已刮成＋元数据齐（封面＋标题），且不在
/// 隐藏集合（虚拟集中的广告）里。
bool wallRecordEligible(ScrapeRecord record, {required Set<String> hiddenKeys}) {
  final meta = record.meta;
  return record.scraped &&
      meta != null &&
      meta.complete &&
      !hiddenKeys.contains(record.key);
}

/// 从记录集投影墙面条目：只收能上的、只收在册网盘的、选中了
/// 某家时只收那家；按更新时间倒序（最近更新在前）。
List<WallEntry> buildWallEntries(
  Iterable<ScrapeRecord> records, {
  required Set<String> providers,
  required Set<String> hiddenKeys,
  String onlyProvider = '',
}) {
  final entries = <WallEntry>[
    for (final record in records)
      if (wallRecordEligible(record, hiddenKeys: hiddenKeys))
        WallEntry(record),
  ]..removeWhere(
    (entry) =>
        !providers.contains(entry.providerId) ||
        (onlyProvider.isNotEmpty && entry.providerId != onlyProvider),
  );
  entries.sort(
    (a, b) => b.record.updatedAtMs.compareTo(a.record.updatedAtMs),
  );
  return entries;
}

/// 按分类分组：数据驱动——记录里有的分类才成组，一个都不
/// 滤。分类名源站优先（见 [WallEntry.categoryLabel]）：带
/// 源站分类的记录按源站分类名成组，没带的按本地分型成组。
/// 组序：本地分型组走现行分型主类型优先序（国产/FC2/素人/
/// 有码/连写/无码/欧美/影视；优先序没列到的新分型按枚举序
/// 补在其后，未识别殿后）；源站分类组排其后，按组内条数
/// 降序、同数按首次出现序。组内保持更新倒序。
List<(String, List<WallEntry>)> groupWallEntries(List<WallEntry> entries) {
  final kindOrder = <ScrapeKind>[
    for (final kind in primaryKindPrecedence) kind,
    for (final kind in ScrapeKind.values)
      if (!primaryKindPrecedence.contains(kind) &&
          kind != ScrapeKind.unknown)
        kind,
    ScrapeKind.unknown,
  ];
  final byLabel = <String, List<WallEntry>>{};
  final kindRank = <String, int>{};
  final siteSeen = <String, int>{};
  for (final entry in entries) {
    final label = entry.categoryLabel;
    byLabel.putIfAbsent(label, () => []).add(entry);
    if (entry.siteCategory.isEmpty) {
      kindRank[label] = kindOrder.indexOf(entry.kind);
    } else {
      siteSeen.putIfAbsent(label, () => siteSeen.length);
    }
  }
  final labels = byLabel.keys.toList()
    ..sort((a, b) {
      final ra = kindRank[a];
      final rb = kindRank[b];
      if (ra != null && rb != null) return ra.compareTo(rb);
      if (ra != null) return -1;
      if (rb != null) return 1;
      final bySize = byLabel[b]!.length.compareTo(byLabel[a]!.length);
      if (bySize != 0) return bySize;
      return siteSeen[a]!.compareTo(siteSeen[b]!);
    });
  return [for (final label in labels) (label, byLabel[label]!)];
}

/// 大图轮播选条：有大图的按评分降序（同分按更新倒序），上限 8。
List<WallEntry> heroWallEntries(List<WallEntry> entries) {
  final withArt = entries.where((e) => e.backdrop.isNotEmpty).toList()
    ..sort((a, b) {
      final byRating = b.rating.compareTo(a.rating);
      if (byRating != 0) return byRating;
      return b.record.updatedAtMs.compareTo(a.record.updatedAtMs);
    });
  return withArt.take(8).toList();
}

/// 继续观看一条：墙面条目＋它最晚的一条真断点（统一断点层
/// resumePoints，呈现层只读快照）。
class WallContinueEntry {
  const WallContinueEntry({required this.entry, required this.point});

  final WallEntry entry;
  final ResumePointSnapshot point;

  /// 已看占比（0–1）。
  double get progress => point.progress;

  /// 「第N集 · 已看 xx%」副行。
  String get label =>
      '第${point.episodeNumber}集 · 已看 ${(progress * 100).round()}%';
}

/// 继续观看选条：断点只认网盘作品（来源 cloud: 开头）、且必须
/// 对得上墙面条目（有刮削封面才呈现，没封面不编造）；同一作品
/// 多集断点只取最晚更新的一条；按断点更新倒序，上限 12。
List<WallContinueEntry> buildContinueEntries(
  List<WallEntry> entries,
  List<ResumePointSnapshot> points,
) {
  final byKey = {for (final entry in entries) entry.record.key: entry};
  final latest = <String, ResumePointSnapshot>{};
  for (final point in points) {
    if (!point.source.startsWith('cloud:')) continue;
    if (!byKey.containsKey(point.workId)) continue;
    final prev = latest[point.workId];
    if (prev == null || point.updatedAtMs > prev.updatedAtMs) {
      latest[point.workId] = point;
    }
  }
  final result = [
    for (final e in latest.entries)
      WallContinueEntry(entry: byKey[e.key]!, point: e.value),
  ]..sort((a, b) => b.point.updatedAtMs.compareTo(a.point.updatedAtMs));
  return result.take(12).toList();
}

/// 按库（网盘）分组：组序按宿主给的网盘顺序（driveOrder），
/// 不在顺序表里的网盘殿后；组内保持更新倒序。
List<(String, List<WallEntry>)> groupWallEntriesByDrive(
  List<WallEntry> entries,
  List<String> driveOrder,
) {
  final byDrive = <String, List<WallEntry>>{};
  for (final entry in entries) {
    byDrive.putIfAbsent(entry.providerId, () => []).add(entry);
  }
  final ordered = <(String, List<WallEntry>)>[];
  for (final id in driveOrder) {
    final list = byDrive.remove(id);
    if (list != null) ordered.add((id, list));
  }
  for (final e in byDrive.entries) {
    ordered.add((e.key, e.value));
  }
  return ordered;
}

/// 国家段呈现序（成人内容体系）：日本／国产／欧美／韩国／其他。
const List<String> wallCountryOrder = ['日本', '国产', '欧美', '韩国', '其他'];

/// 一条记录归哪个国家（推导表，成人分型为准）：
/// 有码/无码/FC2/素人/连写cid → 日本；国产分型、自拍分型
/// → 国产（自拍是国产成人内容，与用户点名的「国产成人、
/// 自拍」同系）；欧美分型 → 欧美；普通影视分型无分型身
/// 份，只能靠刮削 genres 里的国家词推（韩国/日本/国产·中
/// 国·华语/欧美·美国·英国），推不出归「其他」；未识别分
/// 型不进国家段（回 null）。
String? wallCountryOf(WallEntry entry) {
  switch (entry.kind) {
    case ScrapeKind.coded:
    case ScrapeKind.uncensored:
    case ScrapeKind.fc2:
    case ScrapeKind.amateur:
    case ScrapeKind.cidJoined:
      return '日本';
    case ScrapeKind.guochan:
    case ScrapeKind.zipai:
      return '国产';
    case ScrapeKind.western:
      return '欧美';
    case ScrapeKind.normal:
      return _countryFromGenres(entry.meta.genres) ?? '其他';
    case ScrapeKind.unknown:
      return null;
  }
}

String? _countryFromGenres(List<String> genres) {
  final joined = genres.join(' ');
  if (joined.contains('韩国')) return '韩国';
  if (joined.contains('日本')) return '日本';
  if (joined.contains('国产') ||
      joined.contains('中国') ||
      joined.contains('华语')) {
    return '国产';
  }
  if (joined.contains('欧美') ||
      joined.contains('美国') ||
      joined.contains('英国')) {
    return '欧美';
  }
  return null;
}

/// 按国家分组：只出有内容的国家，组序走 [wallCountryOrder]，
/// 组内保持更新倒序；归不出国家的记录不进任何组。
List<(String, List<WallEntry>)> groupWallEntriesByCountry(
  List<WallEntry> entries,
) {
  final byCountry = <String, List<WallEntry>>{};
  for (final entry in entries) {
    final country = wallCountryOf(entry);
    if (country == null) continue;
    byCountry.putIfAbsent(country, () => []).add(entry);
  }
  return [
    for (final country in wallCountryOrder)
      if (byCountry[country] != null) (country, byCountry[country]!),
  ];
}

/// 按年代分组：近 5 年逐年（今年起往前 5 个年份各一组），
/// 再往前按年代合并（「2020年代」「2010年代」「2000年代」），
/// 2000 年以前归「更早」。年份取不到/明显不合法（<1900 或
/// 超出明年）的记录不进任何组，不瞎归。组序：逐年降序 →
/// 年代降序 → 更早殿后；组内保持更新倒序。
List<(String, List<WallEntry>)> groupWallEntriesByYear(
  List<WallEntry> entries, {
  int? currentYear,
}) {
  final now = currentYear ?? DateTime.now().year;
  final recentStart = now - 4;
  final individual = <int, List<WallEntry>>{};
  final decades = <int, List<WallEntry>>{};
  final earlier = <WallEntry>[];
  for (final entry in entries) {
    final year = int.tryParse(entry.year);
    if (year == null || year < 1900 || year > now + 1) continue;
    if (year >= recentStart) {
      individual.putIfAbsent(year, () => []).add(entry);
    } else if (year >= 2000) {
      decades.putIfAbsent((year ~/ 10) * 10, () => []).add(entry);
    } else {
      earlier.add(entry);
    }
  }
  final yearsDesc = individual.keys.toList()..sort((a, b) => b.compareTo(a));
  final decadesDesc = decades.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final year in yearsDesc) ('$year', individual[year]!),
    for (final decade in decadesDesc) ('$decade年代', decades[decade]!),
    if (earlier.isNotEmpty) ('更早', earlier),
  ];
}

/// 虚拟集中的广告在当前筛选下有几条（墙面广告入口计数）。
int countWallAds(
  Set<String> adKeys, {
  required Set<String> providers,
  String onlyProvider = '',
}) {
  var count = 0;
  for (final key in adKeys) {
    final idx = key.indexOf(':');
    final provider = idx < 0 ? '' : key.substring(0, idx);
    if (!providers.contains(provider)) continue;
    if (onlyProvider.isNotEmpty && provider != onlyProvider) continue;
    count++;
  }
  return count;
}

/// 封面图（加载失败/为空回占位，不抛错不编图）。
class _WallImage extends StatelessWidget {
  const _WallImage(this.url);

  final String url;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.image_outlined, size: 32)),
    );
    if (url.isEmpty) return placeholder;
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder,
      loadingBuilder: (_, child, progress) =>
          progress == null ? child : placeholder,
    );
  }
}

/// 横版卡（16:9）：图在上、左上角评分角标（只显真评分，
/// 没刮到不显）、标题＋副行在卡下——照媒体库式海报墙的排
/// 版。图走 [WallEntry.landscapeImage] 的取图口径（横版图
/// 优先、竖海报居中裁切）。[width] 为空时撑满父级给的宽度
/// （网格用），不为空时定宽（横滑行用）。
class WallLandscapeCard extends StatelessWidget {
  const WallLandscapeCard({
    super.key,
    required this.entry,
    required this.onTap,
    this.sublabel,
    this.progress,
    this.width,
  });

  final WallEntry entry;
  final VoidCallback onTap;
  final String? sublabel;
  final double? progress;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _WallImage(entry.landscapeImage),
                if (entry.rating > 0)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        entry.rating.toStringAsFixed(1),
                        style: const TextStyle(
                          color: Colors.amber,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                if (progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      backgroundColor: Colors.black45,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          entry.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        if (sublabel != null)
          Text(
            sublabel!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
    return GestureDetector(
      onTap: onTap,
      child: width == null ? card : SizedBox(width: width, child: card),
    );
  }
}

/// 横版卡网格布局（最近更新/分组整页共用）：窄屏 2 列、
/// 宽屏按 300 一档递增（3–5 列）；格高按图高＋标题副行高
/// 实算（随字体缩放），不溢出。
SliverGridDelegate wallLandscapeGridDelegate(
  BuildContext context,
  double width,
) {
  final columns = width < 600 ? 2 : (width / 300).floor().clamp(3, 5);
  final spacing = width < 600 ? 10.0 : 16.0;
  final tileWidth = (width - (columns - 1) * spacing) / columns;
  final scaler = MediaQuery.textScalerOf(context);
  final textHeight = scaler.scale(13) * 2.7 + 6 + scaler.scale(11) * 1.4 + 4;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: 14,
    crossAxisSpacing: spacing,
    mainAxisExtent: (tileWidth * 9 / 16 + textHeight).ceilToDouble(),
  );
}

/// 横滑行里横版卡的定宽与行高（卡宽 208 → 图高 117，余下
/// 是标题两行＋副行）。
const double wallLandscapeCardWidth = 208;
const double wallLandscapeRowHeight = 182;

/// 媒体库海报墙主体（可滚动）。区块顺序照媒体库式首页三段
/// 式：大图轮播 → 继续观看 → 最近更新 → 媒体库（按网盘分库
/// 横滑）→ 分型（分组卡横滑，含广告集中入口）。
class DriveMediaWall extends StatefulWidget {
  const DriveMediaWall({
    super.key,
    required this.entries,
    required this.repository,
    required this.onOpenEntry,
    required this.onOpenList,
    this.continueEntries = const [],
    this.driveNames = const {},
    this.driveOrder = const [],
    this.adCount = 0,
    this.onOpenAds,
    this.onOpenActressIndex,
    this.onOpenActress,
    this.avatarResolver,
    this.avatarFetchBytes,
  });

  /// 全部墙面条目（已按更新倒序）。
  final List<WallEntry> entries;

  /// 继续观看条目（真断点＋有刮削封面才有；空则整段不显）。
  final List<WallContinueEntry> continueEntries;

  /// 网盘 id → 显示名（分库标题用）。
  final Map<String, String> driveNames;

  /// 网盘呈现顺序（宿主站序）。
  final List<String> driveOrder;
  final AppRepository repository;
  final ValueChanged<WallEntry> onOpenEntry;

  /// 打开一整组（分型组/某个库）的整页海报流。
  final void Function(String title, List<WallEntry> entries) onOpenList;

  /// 虚拟集中的广告条数（当前筛选下）；0 时不显广告入口。
  final int adCount;
  final VoidCallback? onOpenAds;

  /// 打开女优索引页（全量名单＋搜索）；宿主不给则「女优专
  /// 辑」段头不挂点击。段本身只在有带女优信息的记录且给了
  /// [onOpenActress] 时才出现（空态不占位、不拿别的名单顶）。
  final VoidCallback? onOpenActressIndex;

  /// 打开一位女优的专辑页（她的全部网盘作品）。
  final ValueChanged<DriveActressEntry>? onOpenActress;

  /// 头像候选解析器/字节取数注入（测试用；生产不传、走共用
  /// 单例与真实取数）。只喂「女优专辑」段的头像卡。
  final ActressAvatarResolver? avatarResolver;
  final AvatarRawFetch? avatarFetchBytes;

  @override
  State<DriveMediaWall> createState() => _DriveMediaWallState();
}

class _DriveMediaWallState extends State<DriveMediaWall> {
  final _heroController = PageController();
  Timer? _heroTimer;
  var _heroPage = 0;

  List<WallEntry> get _heroes => heroWallEntries(widget.entries);

  @override
  void initState() {
    super.initState();
    _heroTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final heroes = _heroes;
      if (!mounted || heroes.length < 2 || !_heroController.hasClients) {
        return;
      }
      final next = (_heroPage + 1) % heroes.length;
      _heroController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _heroTimer?.cancel();
    _heroController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heroes = _heroes;
    final drives = groupWallEntriesByDrive(widget.entries, widget.driveOrder);
    final kinds = groupWallEntries(widget.entries);
    final countries = groupWallEntriesByCountry(widget.entries);
    final years = groupWallEntriesByYear(widget.entries);
    final actresses = buildDriveActressIndex(widget.entries);
    final recent = widget.entries.take(18).toList();
    return ListView(
      key: const ValueKey('drive-media-wall'),
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (heroes.isNotEmpty) _heroCarousel(heroes),
        if (widget.continueEntries.isNotEmpty) ...[
          _sectionHeader('继续观看', ''),
          SizedBox(
            height: wallLandscapeRowHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: widget.continueEntries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  _continueCard(widget.continueEntries[index]),
            ),
          ),
        ],
        _sectionHeader('最近更新', ''),
        LayoutBuilder(
          builder: (context, constraints) {
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              gridDelegate: wallLandscapeGridDelegate(
                context,
                constraints.maxWidth - 24,
              ),
              itemCount: recent.length,
              itemBuilder: (context, index) {
                final entry = recent[index];
                return WallLandscapeCard(
                  key: ValueKey('wall-recent-${entry.record.key}'),
                  entry: entry,
                  sublabel: entry.subtitle,
                  onTap: () => widget.onOpenEntry(entry),
                );
              },
            );
          },
        ),
        _sectionHeader('媒体库', '${drives.length}'),
        for (final (providerId, driveEntries) in drives) ...[
          _driveHeader(providerId, driveEntries),
          SizedBox(
            height: wallLandscapeRowHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: driveEntries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  _posterCard(driveEntries[index]),
            ),
          ),
        ],
        _sectionHeader('分类', '${kinds.length}'),
        SizedBox(
          height: 144,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: kinds.length + (widget.adCount > 0 ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              if (index >= kinds.length) return _adGroupCard();
              final (label, entries) = kinds[index];
              return _groupCard(label, entries);
            },
          ),
        ),
        if (countries.isNotEmpty) ...[
          _sectionHeader('国家', '${countries.length}'),
          SizedBox(
            height: 144,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: countries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final (name, entries) = countries[index];
                return _namedGroupCard(
                  keyName: 'wall-country-$name',
                  title: name,
                  entries: entries,
                );
              },
            ),
          ),
        ],
        if (years.isNotEmpty) ...[
          _sectionHeader('年代', '${years.length}'),
          SizedBox(
            height: 144,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: years.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final (label, entries) = years[index];
                return _namedGroupCard(
                  keyName: 'wall-year-$label',
                  title: label,
                  entries: entries,
                );
              },
            ),
          ),
        ],
        if (actresses.isNotEmpty && widget.onOpenActress != null) ...[
          InkWell(
            key: const ValueKey('wall-actress-header'),
            onTap: widget.onOpenActressIndex,
            child: _sectionHeader('女优专辑', '${actresses.length}'),
          ),
          SizedBox(
            height: 140,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: actresses.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final actress = actresses[index];
                return DriveActressCard(
                  key: ValueKey('wall-actress-${actress.name}'),
                  actress: actress,
                  width: 96,
                  avatarResolver: widget.avatarResolver,
                  avatarFetchBytes: widget.avatarFetchBytes,
                  onTap: () => widget.onOpenActress!(actress),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  /// 库标题行：网盘名＋条数，点整行进该库整页海报流。
  Widget _driveHeader(String providerId, List<WallEntry> entries) {
    final name = widget.driveNames[providerId] ?? providerId;
    return InkWell(
      key: ValueKey('wall-drive-$providerId'),
      onTap: () => widget.onOpenList(name, entries),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Row(
          children: [
            Text(
              name,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Text(
              '${entries.length} 部',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 横滑横版卡（继续观看/分库行共用）：16:9 横图＋评分
  /// 角标＋标题＋副行。
  Widget _posterCard(
    WallEntry entry, {
    String? sublabel,
    double? progress,
    String? keyPrefix,
  }) {
    return WallLandscapeCard(
      key: ValueKey('${keyPrefix ?? 'wall-poster'}-${entry.record.key}'),
      entry: entry,
      width: wallLandscapeCardWidth,
      sublabel: sublabel,
      progress: progress,
      onTap: () => widget.onOpenEntry(entry),
    );
  }

  Widget _continueCard(WallContinueEntry item) {
    return _posterCard(
      item.entry,
      sublabel: item.label,
      progress: item.progress,
      keyPrefix: 'wall-continue',
    );
  }

  Widget _sectionHeader(String title, String trailing) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          if (trailing.isNotEmpty)
            Text(
              trailing,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _heroCarousel(List<WallEntry> heroes) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1.35,
          child: PageView.builder(
            controller: _heroController,
            itemCount: heroes.length,
            onPageChanged: (page) => setState(() => _heroPage = page),
            itemBuilder: (context, index) {
              final entry = heroes[index];
              // 有横版图（fanart）直接铺满；只有竖封面时按媒体
              // 库通行的降级：竖封面放大模糊垫底＋前景立海报，
              // 不把竖图生拉成横图。
              final hasFanart = entry.meta.fanartUrl.isNotEmpty;
              return GestureDetector(
                key: ValueKey('wall-hero-${entry.record.key}'),
                onTap: () => widget.onOpenEntry(entry),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasFanart)
                      _WallImage(entry.backdrop)
                    else ...[
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 24,
                          sigmaY: 24,
                        ),
                        child: Transform.scale(
                          scale: 1.4,
                          child: _WallImage(entry.cover),
                        ),
                      ),
                      const ColoredBox(color: Colors.black38),
                    ],
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black87],
                          stops: [0.45, 1],
                        ),
                      ),
                    ),
                    if (!hasFanart)
                      Positioned(
                        right: 16,
                        bottom: 44,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 74,
                            height: 111,
                            child: _WallImage(entry.cover),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 16,
                      right: hasFanart ? 16 : 106,
                      bottom: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              // 评分角标：有真评分才显，0 不编造。
                              if (entry.rating > 0) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.amber.shade700,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '★ ${entry.rating.toStringAsFixed(1)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: Text(
                                  entry.heroLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (heroes.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < heroes.length; i++)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _heroPage
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// 分组卡：组内前几张封面拼贴＋分类名＋条数（照截图宽卡形）。
  Widget _groupCard(String label, List<WallEntry> entries) {
    return _namedGroupCard(
      keyName: 'wall-group-$label',
      title: label,
      entries: entries,
    );
  }

  /// 命名分组卡（分型/国家/年代共用）：组内前几张封面拼贴
  /// ＋组名＋真实条数，点卡进该组整页海报流。
  Widget _namedGroupCard({
    required String keyName,
    required String title,
    required List<WallEntry> entries,
  }) {
    final strips = entries.take(3).toList();
    return GestureDetector(
      key: ValueKey(keyName),
      onTap: () => widget.onOpenList(title, entries),
      child: SizedBox(
        width: 168,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 92,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final entry in strips)
                      Expanded(child: _WallImage(entry.cover)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            Text(
              '${entries.length} 部',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 广告集中入口卡：与分组卡同位，点进去还是「广告·未识别」
  /// 那个集合（宿主切文件夹视图筛选呈现）。
  Widget _adGroupCard() {
    return GestureDetector(
      key: const ValueKey('wall-group-ads'),
      onTap: widget.onOpenAds,
      child: SizedBox(
        width: 168,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 92,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Center(
                  child: Icon(Icons.block_outlined, size: 36),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              adCollectionName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            Text(
              '${widget.adCount} 条',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分组/最近更新的整页海报流（点分组卡进来）：海报网格，点卡
/// 回宿主同一条分发。
class DriveMediaGroupPage extends StatelessWidget {
  const DriveMediaGroupPage({
    super.key,
    required this.title,
    required this.entries,
    required this.repository,
    required this.onOpenEntry,
  });

  final String title;
  final List<WallEntry> entries;
  final AppRepository repository;
  final ValueChanged<WallEntry> onOpenEntry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            gridDelegate: wallLandscapeGridDelegate(
              context,
              constraints.maxWidth - 24,
            ),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return WallLandscapeCard(
                key: ValueKey('wall-group-item-${entry.record.key}'),
                entry: entry,
                sublabel: entry.subtitle,
                onTap: () => onOpenEntry(entry),
              );
            },
          );
        },
      ),
    );
  }
}
