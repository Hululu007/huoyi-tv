/// 网盘媒体库「女优专辑」索引（2026-12-02 用户令「新增女优
/// 专辑索引，和女优库」）：照女优库名单的形态（头像卡＋名字
/// ＋作品数、带搜索、三列网格），但数据只从网盘刮削记录聚
/// 合——不读女优库数据库、不与导入库名单混排、不互相冒充。
///
/// 口径：
/// - 只收成人分型（[scrapeAdultKinds]）记录的女优名字段
///   （ScrapedMeta.actresses）；普通影视的演职员名单（TMDB
///   cast 同样塞在 actresses 字段里）不是女优口径，不进索引。
/// - 没有女优名的记录就是没有：不从标题拆名、不编造。
/// - **头像是必备项**（2026-12-02 07:51 用户追加令）：卡面
///   与专辑页头一律走女优库共用的 [ActressAvatarImage] 候选
///   链——记录自带的逐人头像 → 上次成功缓存 → JavDB 按名补
///   → 潮流按名补，补到落本地成功账按名复用（读取优先级
///   缓存＞没有）；打开页面时缺谁补谁、后台补不挡页面。全
///   链都补不到才用她作品的封面顶着显示（占位位就是封面，
///   加载中也先顶着），封面也没有才出名字首字占位。
/// - 作品数＝她在当前墙面条目集里的真实记录数（一部记录在
///   一人名下只计一次，哪怕元数据里同名写了两遍）。
/// - 点人进专辑页，作品点卡交回宿主现行分发，本文件不新造
///   播放链；聚合只读记录，不动网盘文件与刮削/整理逻辑。
library;

import 'package:flutter/material.dart';

import '../actress/actress_avatar.dart';
import 'drive_media_wall.dart';
import 'scrape_store.dart';

/// 索引里的一位女优：名字＋她在网盘里的全部墙面条目
/// （保持墙面条目序＝更新倒序）＋展示用图（真字段推导）。
class DriveActressEntry {
  const DriveActressEntry({
    required this.name,
    required this.works,
    required this.avatarUrl,
    required this.coverUrl,
  });

  final String name;
  final List<WallEntry> works;

  /// 记录里真有的逐人头像（actressAvatars），没有为空。
  final String avatarUrl;

  /// 她作品里第一张真封面（头像缺位时的回落图），没有为空。
  final String coverUrl;

  /// 作品数＝真实记录数。
  int get count => works.length;

  /// 聚合时记录里就带真头像（actressAvatars 命中）——头像
  /// 来源对账用：true＝记录自带；false＝靠打开页面时按名补
  /// （JavDB/潮流）或封面顶替。
  bool get hasRecordAvatar => avatarUrl.isNotEmpty;

  /// 卡面图：头像优先、其次作品封面、都没有为空（界面出占位）。
  String get imageUrl => avatarUrl.isNotEmpty ? avatarUrl : coverUrl;
}

/// 从墙面条目集聚合女优索引（纯函数）：成人分型、女优名非
/// 空才收；同名合并一条；排序默认作品数多在前、同数按名
/// 字序（保证呈现稳定）。
List<DriveActressEntry> buildDriveActressIndex(Iterable<WallEntry> entries) {
  final worksByName = <String, List<WallEntry>>{};
  final avatarByName = <String, String>{};
  for (final entry in entries) {
    if (!scrapeAdultKinds.contains(entry.kind)) continue;
    final meta = entry.meta;
    final seen = <String>{};
    for (final raw in meta.actresses) {
      final name = raw.trim();
      if (name.isEmpty || !seen.add(name)) continue;
      worksByName.putIfAbsent(name, () => []).add(entry);
    }
    for (final avatar in meta.actressAvatars.entries) {
      final name = avatar.key.trim();
      if (name.isEmpty || avatar.value.isEmpty) continue;
      avatarByName.putIfAbsent(name, () => avatar.value);
    }
  }
  final result = <DriveActressEntry>[
    for (final e in worksByName.entries)
      DriveActressEntry(
        name: e.key,
        works: e.value,
        avatarUrl: avatarByName[e.key] ?? '',
        coverUrl: _firstCover(e.value),
      ),
  ]..sort((a, b) {
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : a.name.compareTo(b.name);
  });
  return result;
}

String _firstCover(List<WallEntry> works) {
  for (final work in works) {
    if (work.cover.isNotEmpty) return work.cover;
  }
  return '';
}

/// 索引页搜索（纯函数）：按名包含命中（大小写不敏感），空
/// 词回全量。
List<DriveActressEntry> filterDriveActressIndex(
  List<DriveActressEntry> index,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return index;
  return [
    for (final actress in index)
      if (actress.name.toLowerCase().contains(q)) actress,
  ];
}

/// 女优卡面图（头像必备口径）：走女优库共用 [ActressAvatarImage]
/// 候选链——记录自带头像作首选候选，上次成功缓存更优先，
/// 耗尽后按名去 JavDB/潮流补，补到记成功账按名复用；加载
/// 中与全链补不到时先用她作品的封面顶着（占位位），封面也
/// 没有才出名字首字占位。全程后台异步，不挡页面。
class _DriveActressImage extends StatelessWidget {
  const _DriveActressImage({
    required this.actress,
    this.resolver,
    this.fetchBytes,
  });

  final DriveActressEntry actress;

  /// 测试注入：候选解析器（带假 store/假按名表）。
  final ActressAvatarResolver? resolver;

  /// 测试注入：原始字节取数。
  final AvatarRawFetch? fetchBytes;

  @override
  Widget build(BuildContext context) {
    final cover = actress.coverUrl;
    return ActressAvatarImage(
      name: actress.name,
      candidates: [
        if (actress.avatarUrl.isNotEmpty) actress.avatarUrl,
      ],
      placeholder: cover.isNotEmpty
          ? _CoverPlaceholder(url: cover, name: actress.name)
          : _InitialPlaceholder(name: actress.name),
      resolver: resolver,
      fetchBytes: fetchBytes,
    );
  }
}

/// 封面顶替占位：真封面铺满；封面本身加载失败/为空回首字。
class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.url, required this.name});

  final String url;
  final String name;

  @override
  Widget build(BuildContext context) {
    final fallback = _InitialPlaceholder(name: name);
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
      loadingBuilder: (_, child, progress) =>
          progress == null ? child : fallback,
    );
  }
}

/// 名字首字占位（没头像也没封面时的最后形态，不编图）。
class _InitialPlaceholder extends StatelessWidget {
  const _InitialPlaceholder({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Text(
          name.isEmpty ? '?' : name.characters.first,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// 女优卡（索引网格与墙面横滑段共用，照女优库名单卡形态）：
/// 方形圆角图在上、名字居中加粗、其下「N 部」灰字。[width]
/// 为空撑满父级（网格用），不为空定宽（横滑段用）。
class DriveActressCard extends StatelessWidget {
  const DriveActressCard({
    super.key,
    required this.actress,
    required this.onTap,
    this.width,
    this.avatarResolver,
    this.avatarFetchBytes,
  });

  final DriveActressEntry actress;
  final VoidCallback onTap;
  final double? width;

  /// 测试注入：头像候选解析器/字节取数（生产走共用单例）。
  final ActressAvatarResolver? avatarResolver;
  final AvatarRawFetch? avatarFetchBytes;

  @override
  Widget build(BuildContext context) {
    final card = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 1 / 0.85,
              child: _DriveActressImage(
                actress: actress,
                resolver: avatarResolver,
                fetchBytes: avatarFetchBytes,
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            actress.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            '${actress.count} 部',
            maxLines: 1,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    return width == null ? card : SizedBox(width: width, child: card);
  }
}

/// 女优索引页：搜索＋三列网格名单。数据由宿主从当前墙面条
/// 目聚合好传入，本页只呈现与搜索，不再读任何库。
class DriveActressIndexPage extends StatefulWidget {
  const DriveActressIndexPage({
    super.key,
    required this.actresses,
    required this.onOpenEntry,
    this.avatarResolver,
    this.avatarFetchBytes,
  });

  final List<DriveActressEntry> actresses;
  final ValueChanged<WallEntry> onOpenEntry;

  /// 测试注入：头像候选解析器/字节取数（生产走共用单例）。
  final ActressAvatarResolver? avatarResolver;
  final AvatarRawFetch? avatarFetchBytes;

  @override
  State<DriveActressIndexPage> createState() => _DriveActressIndexPageState();
}

class _DriveActressIndexPageState extends State<DriveActressIndexPage> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = filterDriveActressIndex(widget.actresses, _query);
    return Scaffold(
      appBar: AppBar(title: const Text('女优专辑')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              key: const ValueKey('drive-actress-search'),
              decoration: const InputDecoration(
                hintText: '搜索女优名',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _query.trim().isEmpty
                    ? '共 ${widget.actresses.length} 人'
                    : '找到 ${filtered.length} 人',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(child: _grid(filtered)),
        ],
      ),
    );
  }

  Widget _grid(List<DriveActressEntry> actresses) {
    if (widget.actresses.isEmpty) {
      return const Center(child: Text('还没有带女优信息的刮削内容'));
    }
    if (actresses.isEmpty) {
      return const Center(child: Text('没有找到这位女优'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 3;
        const spacing = 12.0;
        final tileWidth =
            (constraints.maxWidth - 24 - (columns - 1) * spacing) / columns;
        final scaler = MediaQuery.textScalerOf(context);
        final textHeight = scaler.scale(13.5) * 1.4 + 7 + scaler.scale(11) * 1.4 + 6;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: spacing,
            mainAxisSpacing: 14,
            mainAxisExtent: tileWidth * 0.85 + textHeight,
          ),
          itemCount: actresses.length,
          itemBuilder: (context, index) {
            final actress = actresses[index];
            return DriveActressCard(
              key: ValueKey('drive-actress-${actress.name}'),
              actress: actress,
              avatarResolver: widget.avatarResolver,
              avatarFetchBytes: widget.avatarFetchBytes,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DriveActressAlbumPage(
                    actress: actress,
                    onOpenEntry: widget.onOpenEntry,
                    avatarResolver: widget.avatarResolver,
                    avatarFetchBytes: widget.avatarFetchBytes,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 女优专辑页：页头（头像＋名字＋作品数）＋她全部网盘作品
/// 的横版卡网格，点卡交回宿主现行分发。
class DriveActressAlbumPage extends StatelessWidget {
  const DriveActressAlbumPage({
    super.key,
    required this.actress,
    required this.onOpenEntry,
    this.avatarResolver,
    this.avatarFetchBytes,
  });

  final DriveActressEntry actress;
  final ValueChanged<WallEntry> onOpenEntry;

  /// 测试注入：头像候选解析器/字节取数（生产走共用单例）。
  final ActressAvatarResolver? avatarResolver;
  final AvatarRawFetch? avatarFetchBytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(actress.name)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: _DriveActressImage(
                      actress: actress,
                      resolver: avatarResolver,
                      fetchBytes: avatarFetchBytes,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        actress.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '网盘里共 ${actress.count} 部',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  gridDelegate: wallLandscapeGridDelegate(
                    context,
                    constraints.maxWidth - 24,
                  ),
                  itemCount: actress.works.length,
                  itemBuilder: (context, index) {
                    final entry = actress.works[index];
                    return WallLandscapeCard(
                      key: ValueKey(
                        'drive-actress-work-${entry.record.key}',
                      ),
                      entry: entry,
                      sublabel: entry.subtitle,
                      onTap: () => onOpenEntry(entry),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
