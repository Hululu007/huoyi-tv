import '../models.dart';
import 'actress_mjv_mapping.dart';
import 'missav_categories.dart' show normalizeAvCategoryName;

/// 1wk 站点分类框架（2026-12-01 纠正批，用户 10:09 亲口
/// 纠正「我让你把演员库首页站点换成1wk的你没有换」）：
/// 演员库的在线站点由 MissAV 换成 1wk——分类框架以 1wk
/// 分类为准，数据库作品分类往 1wk 分类上模糊靠（照原
/// MissAV 映射同法：映射得上进对应分类、映射不上留在总
/// 流不硬塞、不丢作品）。MissAV 框架（missav_categories.
/// dart）本体保留：尾段回落与数据层仍用它，两套框架并存、
/// 演员库页面自本批起只认本框架。
///
/// 分类集与顺序照本树 1wk 蜘蛛（assets/py_spiders/onewk.py
/// 的 _classes() 实表：27 个静态类 + MyAV 标签 43 + 年份
/// 7 = 77 类）原样搬（去重后 76，见下），不许凭印象改名
/// 改序。tid 与蜘蛛
/// categoryContent 的 type_id 一致，取 1wk 在线内容时直
/// 接用；myavtag 的令牌与蜘蛛 MYAV_TAGS/MYAV_YEARS 常量
/// 逐字一致（机械提取，令牌变了两处一起改）。注意蜘蛛
/// 原表自带一处重复令牌（「闷骚护」与「闷骚护士」共用同
/// 一令牌，站方数据如此）：同 tid 点开本就是同一分类，
/// 本表按 tid 去重只留先出现的「视频·闷骚护」一条——留
/// 两条会让分类胶囊行撞键崩页（2026-12-01 本批实测），
/// 故本表 76 条、tid 全唯一。
class OnewkCategory {
  const OnewkCategory(this.tid, this.name);

  /// 蜘蛛分类 id（如 coded、idx:coded_tag、rank:daily）。
  final String tid;

  /// 站内显示名（与蜘蛛 _classes() 的 type_name 一致）。
  final String name;

  /// 合并视图里的分类 id（带 onewk: 前缀，与其它来源的
  /// 分类 id 隔开）。
  String get rowId => 'onewk:$tid';
}

/// 1wk 全分类（蜘蛛 _classes() 原序）。
const kOnewkCategories = <OnewkCategory>[
  OnewkCategory('coded', '有码'),
  OnewkCategory('grp:coded_hot', '有码·热门标签'),
  OnewkCategory('grp:coded_makers', '有码·片商新番'),
  OnewkCategory('idx:coded_maker', '有码·片商索引'),
  OnewkCategory('idx:coded_actress', '有码·女优索引'),
  OnewkCategory('idx:coded_actor', '有码·男优索引'),
  OnewkCategory('idx:coded_tag', '有码·TAG索引'),
  OnewkCategory('western', '欧美'),
  OnewkCategory('idx:western_maker', '欧美·片商索引'),
  OnewkCategory('idx:western_actress', '欧美·女优索引'),
  OnewkCategory('idx:western_tag', '欧美·TAG索引'),
  OnewkCategory('domestic', '国产'),
  OnewkCategory('idx:domestic_actress', '国产·女优索引'),
  OnewkCategory('idx:domestic_tag', '国产·TAG索引'),
  OnewkCategory('unc', '无码'),
  OnewkCategory('grp:unc_hot', '无码·热门标签'),
  OnewkCategory('grp:unc_makers', '无码·片商新番'),
  OnewkCategory('idx:unc_actress', '无码·女优索引'),
  OnewkCategory('idx:unc_tag', '无码·TAG索引'),
  OnewkCategory('fc2', 'FC2磁力查询'),
  OnewkCategory('grp:fc2_hot', 'FC2·热门标签'),
  OnewkCategory('idx:fc2_series', 'FC2·系列索引'),
  OnewkCategory('idx:fc2_tag', 'FC2·TAG索引'),
  OnewkCategory('rank:daily', '排行榜·日榜'),
  OnewkCategory('rank:weekly', '排行榜·周榜'),
  OnewkCategory('rank:monthly', '排行榜·月榜'),
  OnewkCategory('myav', '视频在线'),
  OnewkCategory('myavtag:ZQltuOlljHgRpfJpmthKYIsgkGq6c8ZCQKNg3CJy_NbTj_JfnCErjIu7ksHRTEALhdWK1RMqFAPnyx_rVGQ7gg==', '视频·日本精品'),
  OnewkCategory('myavtag:wqe4zh6yg0suyl0M7HiAA5SLjgJAFVh-TnJw9mp0sID17ESd6zNVwgfFbFUW-TrRuPQfz2b_gV1C9ZT1TQHMwg==', '视频·韩国御姐'),
  OnewkCategory('myavtag:o0KiQNJ7ioHSACvdtAHJ-5ON107VIfFSpNfagkXasn1QynZv0I_mq-AZpEqWqYIojSfH7IKnpVEhqTgLqclrJQ==', '视频·闷骚护'),
  OnewkCategory('myavtag:Lof8nm207syAUum4_oBcY1KhI-fQtcA3EeGULyiDoFraDSE-TOK5av-ifmuM1plLgMy2R5q-TWNx-mIlrXphIQ==', '视频·野外露出'),
  OnewkCategory('myavtag:290L_2f5k6b2AlJghefMMBCSbySTT8Ws1qe90_--4fdV0-cV26JuVgUsnl29iY3aGxoA36NMQf-JAxHE-rV7Mg==', '视频·萝莉少女'),
  OnewkCategory('myavtag:Q6ixlj-Zoj5OLykb_zWkmBjRXcBEb7nQUeBsdfWCIaTsWFVxdBOoV76-4juw5Ymvj3HidolUnsBDnlXlDktzRg==', '视频·网红流出'),
  OnewkCategory('myavtag:fRZmCPnAp_KPpJjhclmdiq369AGj1BfsUMp3ruJfIG31F5z4CY9yxbCEVqligLplSrsaxiVE2QrPtL2-v9ugDQ==', '视频·欧美精品'),
  OnewkCategory('myavtag:BWckNG_VT9FV4rNQ-kKfbcW_A7jdk9lhn6f0AAPwjGJagN4wlsn_m53oU1A-AzMSDizwzcypjcPe_AxBRpNqGg==', '视频·强奸乱伦'),
  OnewkCategory('myavtag:VMuu2r__hv95ymhc21UHi11paEteUIWlB_wDCuiVGqrOxJawfWyC7pDqsESHIBagzwX1wd8Z7a_2ZljBiZok6g==', '视频·东南亚AV'),
  OnewkCategory('myavtag:Xzb4Sej8TubLz5aj9NNiYvXE3BSpqmenM60I15nQzGZb7Omg5coh_dostV4XtTUEnZ8-WR2lgnWlpIYE0BNW2w==', '视频·人妻熟女'),
  OnewkCategory('myavtag:DInkZebRsHLFvQjL_mhZU5PIbs592mL0dL9uDREerpqRVBuimKgeG-tH3L55C14Ygfoub0d6t1ElU1bw49rMTA==', '视频·女优系列'),
  OnewkCategory('myavtag:Cos7XUu5tK-eNrjG0LtcAU8WVlrBdDnVVcx-13eKGSa-34lsd6B8FocdqdUGdSFkM8m3kTtKnF9P3KOAQGk-bA==', '视频·巨乳美乳'),
  OnewkCategory('myavtag:dqtdEFEZcjAdQ9k-UPN_1aJGzmfTb6qECBEzW80DPdBUUiJNsgeS0SMkS32xOBMUy0zpgld-puYe3k8wzlUuTg==', '视频·恋腿狂魔'),
  OnewkCategory('myavtag:1dwCqvVjGTSJByD7cLvTAwrYNY2SIj79Vh6l_sZ1iGdyPGris7Tuxvtf-wWG_797qIZU5rBG4FPObE3VZh6UMA==', '视频·口交颜射'),
  OnewkCategory('myavtag:YgaQVd9Z55JTRXsdVcO-lIBUKCfuEpsk-zKs5Vr4_Z0WmxCZ2Z1ub73pHfR3us4vISE-oQpqZX5BdsKQH7xE9w==', '视频·欺辱凌辱'),
  OnewkCategory('myavtag:jgTqwXbL5L5NeIuFRL01q_IsQ0u41YV8qwPOgkPf89DEE_ahyEBlhiMjBeXuxuUb9V_qKkbJG2Zd1Q1KYgXdUA==', '视频·亚洲有码'),
  OnewkCategory('myavtag:50X87iYnbn3cnTbmcQxBCCVuSX_a00KTHmj-7myOuhP0F-uSn_Ms32W_ZWs7MnliqlxIRWmTjNxTNoYOzKRXFA==', '视频·风情旗袍'),
  OnewkCategory('myavtag:hKm8NOAx2cwTDPjjGJLMfI2BY52mXPJ2CmA2JlqlKGlkRET0zizvZrGNStXUUHjSClQGPUNuzRQtMQEJsPH6-g==', '视频·中文字幕'),
  OnewkCategory('myavtag:DJqE0zIVJUTenk3gmzzirEH8wuRhyEJChbTIw4A7Y2-TWHhMAQepGj56GKa3EKCWFIqZYPuNasaFubcPKihuyQ==', '视频·成人动漫'),
  OnewkCategory('myavtag:4NAHsoSc44dePhMA0dGCwZe9qJokqVvtVyHbXQguQYoPdMUc0BuR0k_pbN4XLJW0xxorbkO0R2uNP80Ux4KlYQ==', '视频·男同性恋'),
  OnewkCategory('myavtag:tvndC6ZDEwmtOa_jYif4cCvXYDlu7muO4OojkU79AV3zyw91Fn9-6ckxm2VEwf4ZyrVv95o6bo41RT4l_A2t0Q==', '视频·亚洲无码'),
  OnewkCategory('myavtag:JJLVAWy4SVVtLyZcNqcT7I__oEUsU9bZQbTsoDancQJ7_8Jf4LOdQ8_v2CgQ7fQyuGpUGfS--fvo3WpeTmQnnw==', '视频·传媒出品'),
  OnewkCategory('myavtag:xBhyX4cqNOX4OMMZ64n7n_sUSEzIIgemCeKRljGPqtpbKWteRgDsf9yU3Sq5WD3IuwzhCHl5ID0Rc1vNKmKARQ==', '视频·伦理三级'),
  OnewkCategory('myavtag:SeOrHGp1jvNEuhzBxCrdEV3TYFaAWF_mLnl9ipm43NnumCLUPBVKbezOv1y_m9mqorS1fdissuCO_DDro8J2eQ==', '视频·台湾辣妹'),
  OnewkCategory('myavtag:jujM9UoqzGjUNX--BqpQhT3bk29zKKknRf1wHBMTzNP2JEDJM9QlYIT9Nq5lOT7RvbSzhtraIkAgf6YRWDMtEA==', '视频·网曝门'),
  OnewkCategory('myavtag:FDMXIxks3e2kMRw_AxGXXLpjk2nnmmXYF87FH3atA9mz_p22d_6XmEYV7sUY65FuiGnJarAuJt37ie8Fg11zfw==', '视频·国产色情'),
  OnewkCategory('myavtag:84ZrsuMvrr38BZT6_BWIR_Dz778i7ugxlbeFlmJbE3ENp1-JSBm2Fm7ax8F8m__w_AcXmPmXyHcT5hyLPqYENg==', '视频·主播直播'),
  OnewkCategory('myavtag:yJhroGnb3RePlkxAgr8Ah3PjR_A4XWhNLFhIaJtHuRQoi84hMbUr94YSH05qXk6jcXxfUzVSy8X-nZjsrzw4qg==', '视频·剧情介绍'),
  OnewkCategory('myavtag:tZ3J6ptMaphU6w1dzjABzkJhXw67cF_oOqKrO8GKtm6hAkInWG8sLN14634prwD5N5PqFrZX-bcjQE38eI8TfQ==', '视频·唯美港姐'),
  OnewkCategory('myavtag:fKdL2-T4TLRhND1jLezJpgPn9t84il7uyPRCVLnQ-ZR7QWEmdhXc7La45psT7B6eOhpkaZuguy_Km6K9ICvIlg==', '视频·古装扮演'),
  OnewkCategory('myavtag:H84DAn4rBflKbmAJgS13Ko6-yhihPgZyPLvQfwi2iFvKM2MRXksa23fnKrjr7ecNWvA6oGXfGTaQ1NZ1FnAXwQ==', '视频·多人多P'),
  OnewkCategory('myavtag:KNX9_GhRw2K-Jnyw-tjSHlsGPlRzk2-rAZON8J4PB_nZPTU5SDrlHvJq-n9Ns0489C_wfogXdbPgsb1XS6xnOg==', '视频·Cosplay'),
  OnewkCategory('myavtag:UzLepCG02-2ghTLk2hczL9aHoad1_8yS3FwSx42ex8cIfBIwUnK8MQXvV6GZ1Lrt-9ss_RhhF2_m9thcvi25fw==', '视频·可爱学生'),
  OnewkCategory('myavtag:i-lauZZ7_GV1rZDut8XTj62QzqMNy1xwEjZ46u9Ajd05BiOGjsYOck7NZBf7t4re5sPXw5Pj0TrtL5-cQ1AHww==', '视频·瑜伽裤'),
  OnewkCategory('myavtag:BziiLnO9YOj_V7q63zPngynS7rDZ10mVH5XNhdltaYrOY18zrJ6Gv9idXovYtPzg28WViKgiou2eBKgMDmr25g==', '视频·兽耳系列'),
  OnewkCategory('myavtag:l6yrq87mKUq3J_LCnv8p_wCJfMwfP_K0ZJUDss96zFyeOKv7O8RHiHRLkSIMTPs0fqiQL2eYd-q25fECGbynmw==', '视频·女同性恋'),
  OnewkCategory('myavtag:wPTcPztSqHNwqMR3wrW_Vmx60Y0pAih3NJaQZ3m3e3mpjqmY7uWeyTa-C5bqTFuuJouzVvPMr_JYWJal5xzMMA==', '视频·91探花'),
  OnewkCategory('myavtag:o-G9tsS05twJTe6iTA_ZKzpI8NftmUJlB8330nF3JAp1P4Vuk3b5Os29IVbi54gfNHSsc4sfgT9X1PLHGa953w==', '视频·素人自拍'),
  OnewkCategory('myavtag:sRoGhJehAsLzcR4ZZQwfMYd6tmpX9pCzzvVE_xoyjNVfQu6G6T0MRyjTPlYBT0cSRX2qACZfZWNfB_S01-syEg==', '视频·自拍偷拍'),
  OnewkCategory('myavtag:mYnjC3yinEDsq6-opdWqCLNH5Zq9sItL2KcSZJtrQpeiJfUcB74eMB1Dt__tcM9cFxPcCrJDzYU228GzPjy1-g==', '视频·制服丝袜'),
  OnewkCategory('myavtag:NSopWanaB5TZulFyZaXNOu8VOttEFIS6uLi9nTqmprOOzI8iCB3uRSF669JBk1YBUUAVftw51s39yQD9_fvTsQ==', '视频·精品推荐'),
  OnewkCategory('myavtag:OXUS896NeeQWNWyLUBObAMvXh0fPnvpiyUj-n4gauNpcoTCSF0snfqVm085CuHHAzR8xHigaD2l7TPsmcsP9Vg==', '视频·过膝袜'),
  OnewkCategory('myavtag:7Mn70Vpf0eC6duIcbeIJE8DwOLjgN8oLUZ4Lmu6wSbdZjWrWtZNqGxXm83nDKQuDcLXXf_e6tPQoBlCnvaWyBg==', '视频·2026年'),
  OnewkCategory('myavtag:So3bxZbE5EWsWxx9_YB1NpNEBWXpf74yklKFeZkd1UFnuBAeDJWR2vuluXwNbWPE00k-TQafaBzNU4xNW_72QA==', '视频·2025年'),
  OnewkCategory('myavtag:gJumhF7V1f_60Pl3COOnr8KFlgF7tQZWGMrzozxzETaDifFShPuFVBF_BLNhNddhOMlO7USg0mxyAFI4yJ1q4A==', '视频·2024年'),
  OnewkCategory('myavtag:qJhbXWm0DTTcf0-cyIv_Mkpa1Xh70pxWRhvI57jJAi7KM9UDra0JmhP45c5lv1K386t_xBoI1WCTcSenVC__Jg==', '视频·2023年'),
  OnewkCategory('myavtag:D3hit-b0b5q3wf7MYvawAT9jRnT5KFiMCtrRcvIl7C6l91UaKQUJTDfrp4nHpbajNatW3wcyC8WKZdTkpQZIqw==', '视频·2022年'),
  OnewkCategory('myavtag:WmHfV5Mr5a0k0JxSV-e6d8mQVhiFCVMewrY3USw1U0sBhPLH4l-1f6M7-zaHB5MnUWITCthgarQkOl6fG_JtRw==', '视频·2018年'),
  OnewkCategory('myavtag:T0iMuu6qvW1f9cBgdLv33opNlTKCBZ7sEyDhRPfi52XuqAZTyNB4cGd5nL8azHEaXV06uQjARCVk3YjkUuDZUw==', '视频·2000年'),
];

/// 内容分类：站内是作品流、且是库分类映射的承接目标。
/// 索引类（idx:）/组类（grp:）/排行榜（rank:）/MyAV 标签
/// （myavtag:）都是导航结构，不是作品分类粒度，不承接库
/// 分类映射（照 MissAV 框架索引类不承接的同一口径）；
/// 'myav'（视频在线）是作品流但站型不同（MyAV 短视频），
/// 库分类名不会命中它，列在这里只为语义完整。
const kOnewkContentTids = <String>{
  'coded',
  'western',
  'domestic',
  'unc',
  'fc2',
  'myav',
};

/// 排行榜分类：站内按热度排，本地对应物是库内排行榜
/// （video_ranking），与 MissAV 热门类同口径。
const kOnewkRankTids = <String>{
  'rank:daily',
  'rank:weekly',
  'rank:monthly',
};

/// 索引/组分类：站内回的是文件夹条目（索引名卡/组内条
/// 目），不是作品流；在线段靠下钻条目出作品列表。
bool onewkIsIndexTid(String tid) =>
    tid.startsWith('idx:') || tid.startsWith('grp:');

/// 女优/男优索引分类：站内就是人物名册页，名单页选它＝
/// 名单本体（不按作品分类筛人）。
const kOnewkRosterTids = <String>{
  'idx:coded_actress',
  'idx:coded_actor',
  'idx:western_actress',
  'idx:domestic_actress',
  'idx:unc_actress',
};

/// 名单页（女优名单）里一个 1wk 分类的筛人语义（与
/// MissAV 框架的 MissavPersonsSemantics 同四种，独立一
/// 套枚举免得两框架互相牵连）：
/// - [content]：普通内容分类——有该映射分类作品的女优；
/// - [roster]：人物索引类——名单本体，不筛；
/// - [ranking]：排行榜类——名单本体按作品数倒序；
/// - [recent]：'coded' 有码总流——名单本体按最近更新倒
///   序（1wk 首页就是全站新作流，与 MissAV 时间轴类同位）。
enum OnewkPersonsSemantics { content, roster, ranking, recent }

/// 按 tid 取名单页筛人语义（见 [OnewkPersonsSemantics]）。
OnewkPersonsSemantics onewkPersonsSemanticsOf(String tid) {
  if (kOnewkRosterTids.contains(tid)) {
    return OnewkPersonsSemantics.roster;
  }
  if (kOnewkRankTids.contains(tid)) {
    return OnewkPersonsSemantics.ranking;
  }
  if (tid == 'coded') return OnewkPersonsSemantics.recent;
  return OnewkPersonsSemantics.content;
}

/// 按 tid 查分类（rowId 形如 `onewk:<tid>` 也认；tid 本
/// 身带 ':' 的按整串比对，不切分）。
OnewkCategory? onewkCategoryOf(String id) {
  final tid = id.startsWith('onewk:') ? id.substring('onewk:'.length) : id;
  for (final category in kOnewkCategories) {
    if (category.tid == tid) return category;
  }
  return null;
}

/// 标签通道用的标签名（名单页筛人与关联作品页标签通道
/// 共用）：内容分类的显示名本身就是库里的作品标签名
/// （有码/欧美/国产/无码）；MyAV 标签类名是「视频·<标
/// 签>」形——标签在后段，取首段会查到「视频」恒空、标
/// 签通道静默失效；其余带 '·' 的取首段。
String onewkAssocTagName(OnewkCategory category) {
  final parts = category.name.split('·');
  if (parts.length > 1 && parts.first.trim() == '视频') {
    return parts.sublist(1).join('·').trim();
  }
  return parts.first.trim();
}

/// 分类行（只出 1wk 框架，顺序＝蜘蛛原序，胶囊只带名字
/// 不带计数）。
List<CatalogCategory> onewkCategoryRow() => [
  for (final category in kOnewkCategories)
    CatalogCategory(category.rowId, category.name),
];

/// 每个内容分类的可匹配名（显示名首段 + tid 尾段 slug，
/// 都归一化）：库分类名对着这组名做模糊匹配。显示名带
/// '·' 的取首段（'FC2磁力查询' 无 '·'、整名即匹配名）。
List<String> _onewkMatchNames(OnewkCategory category) {
  final slug = category.tid.split(':').last;
  final head = category.name.split('·').first;
  return {
    normalizeAvCategoryName(head),
    normalizeAvCategoryName(category.name),
    normalizeAvCategoryName(slug),
  }.where((name) => name.isNotEmpty).toList();
}

/// 最长公共子序列长度（名称模糊相似度用，与 MissAV 框架
/// 同一算法）。
int _lcsLength(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var prev = List<int>.filled(b.length + 1, 0);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      curr[j] = a[i - 1] == b[j - 1]
          ? prev[j - 1] + 1
          : (prev[j] > curr[j - 1] ? prev[j] : curr[j - 1]);
    }
    final swap = prev;
    prev = curr;
    curr = swap;
  }
  return prev[b.length];
}

/// 名字里有没有汉字：相似度一步只对汉字名启用（同
/// MissAV 框架口径，理由见 missav_categories.dart）。
bool _hasCjk(String value) =>
    value.runes.any((r) => r >= 0x4E00 && r <= 0x9FFF);

/// 库分类名 → 1wk 内容分类 tid 的名称模糊匹配（与 MissAV
/// 框架同一套算法：归一化后先精确、再包含、最后 LCS 相
/// 似度 ≥0.6；候选只限 [kOnewkContentTids] 内容分类）。
///
/// 匹配不到回 null（不硬塞，调用方记未命中清单，其作品
/// 留在 'coded' 总流里出）。马赛克护栏同 MissAV：带
/// 「有码」不带「无码」的绝不映射到「无码」，反之亦然。
String? onewkTidForDbName(String dbName) {
  final source = normalizeAvCategoryName(dbName);
  if (source.isEmpty) return null;
  final sourceCoded = source.contains('有码') && !source.contains('无码');
  final sourceUncoded = source.contains('无码');
  final candidates = [
    for (final category in kOnewkCategories)
      if (kOnewkContentTids.contains(category.tid)) category,
  ];
  bool blocked(OnewkCategory category) {
    if (sourceCoded && category.name.contains('无码')) return true;
    if (sourceUncoded && category.name.contains('有码')) return true;
    return false;
  }

  // 1) 精确命中（显示名或 slug）。
  for (final category in candidates) {
    if (blocked(category)) continue;
    if (_onewkMatchNames(category).contains(source)) return category.tid;
  }
  // 2) 包含命中（任一方包含另一方，候选名至少 2 字；取
  //    命中的候选名最长者，同长取框架靠前者）。
  String? bestTid;
  var bestLength = 0;
  for (final category in candidates) {
    if (blocked(category)) continue;
    for (final candidate in _onewkMatchNames(category)) {
      if (candidate.length < 2) continue;
      if (source.contains(candidate) || candidate.contains(source)) {
        if (candidate.length > bestLength) {
          bestLength = candidate.length;
          bestTid = category.tid;
        }
      }
    }
  }
  if (bestTid != null) return bestTid;
  // 3) 相似度命中（只对汉字名）：LCS / 较短名长 ≥ 0.6
  //    且 LCS ≥ 2，取分数最高者，同分取框架靠前者。
  if (!_hasCjk(source)) return null;
  String? similarTid;
  var bestScore = 0.0;
  for (final category in candidates) {
    if (blocked(category)) continue;
    for (final candidate in _onewkMatchNames(category)) {
      if (!_hasCjk(candidate)) continue;
      final lcs = _lcsLength(source, candidate);
      if (lcs < 2) continue;
      final shorter = source.length < candidate.length
          ? source.length
          : candidate.length;
      final score = lcs / shorter;
      if (score >= 0.6 && score > bestScore) {
        bestScore = score;
        similarTid = category.tid;
      }
    }
  }
  return similarTid;
}

/// 数据库分类 → 1wk 框架的映射结果（按当前库现算，形状
/// 与 MissavMapping 同形，页面可同法消费）。
class OnewkMapping {
  const OnewkMapping({
    required this.mainsByTid,
    required this.brandsByTid,
    required this.unmatchedMains,
    required this.unmatchedBrands,
  });

  /// tid → 映射到该类的库主分类名清单（库内原序）。
  final Map<String, List<String>> mainsByTid;

  /// tid → 映射到该类的库厂牌键清单（小写番号前缀）。
  final Map<String, List<String>> brandsByTid;

  /// 没映射上的库主分类（名字 + 作品数，库内原序）：不硬
  /// 塞、不单独成行，其作品仍在 'coded' 总流里出。
  final List<({String name, int count})> unmatchedMains;

  /// 没映射上的库厂牌（键 + 作品数，库内原序）。
  final List<({String brand, int count})> unmatchedBrands;

  /// 某 1wk 分类映射到的库主分类名（没有回空）。
  List<String> mainsFor(String tid) => mainsByTid[tid] ?? const [];

  /// 某 1wk 分类映射到的库厂牌键（没有回空）。
  List<String> brandsFor(String tid) => brandsByTid[tid] ?? const [];

  /// 有没有任一项映射。
  bool hasLocal(String tid) =>
      mainsFor(tid).isNotEmpty || brandsFor(tid).isNotEmpty;

  /// 整份映射是不是空的（库分类清单没读到/一条都没映射
  /// 上时为真）：调用方据此区分「映射还没就绪」与「这个
  /// 分类本地真没作品」。
  bool get isEmpty => mainsByTid.isEmpty && brandsByTid.isEmpty;

  /// 映射指纹：内容变了指纹就变（页面据此判断要不要作废
  /// 旧筛选结果重查）。
  String get signature {
    final tids = <String>{...mainsByTid.keys, ...brandsByTid.keys}.toList()
      ..sort();
    return [
      for (final tid in tids)
        '$tid=${mainsFor(tid).join(',')}|${brandsFor(tid).join(',')}',
    ].join(';');
  }
}

/// 按库的主分类清单与厂牌清单现算映射（纯函数，页面与
/// 测试共用）。空名主分类跳过。
OnewkMapping buildOnewkMapping({
  required List<({String name, int count})> mains,
  List<({String brand, int count})> brands = const [],
}) {
  final mainsByTid = <String, List<String>>{};
  final brandsByTid = <String, List<String>>{};
  final unmatchedMains = <({String name, int count})>[];
  final unmatchedBrands = <({String brand, int count})>[];
  for (final main in mains) {
    final name = main.name.trim();
    if (name.isEmpty) continue;
    final tid = onewkTidForDbName(name);
    if (tid == null) {
      unmatchedMains.add((name: name, count: main.count));
    } else {
      mainsByTid.putIfAbsent(tid, () => []).add(name);
    }
  }
  for (final facet in brands) {
    final brand = facet.brand.trim().toLowerCase();
    if (brand.isEmpty) continue;
    final tid =
        onewkTidForDbName(brand) ?? onewkTidForDbName(brand.toUpperCase());
    if (tid == null) {
      unmatchedBrands.add((brand: brand, count: facet.count));
    } else {
      brandsByTid.putIfAbsent(tid, () => []).add(brand);
    }
  }
  return OnewkMapping(
    mainsByTid: mainsByTid,
    brandsByTid: brandsByTid,
    unmatchedMains: unmatchedMains,
    unmatchedBrands: unmatchedBrands,
  );
}

/// 尾段回落表一：1wk 分类 → MJV（潮流 chaoliu 蜘蛛）分
/// 类（2026-12-01 纠正批：尾段第一优先改 1wk，MJV/MissAV
/// 降回落不删）。只列语义明确对应的：'coded' 的新作流对
/// MJV 每日更新（与 MissAV release→content_news 同一对
/// 应）；'unc' 对 MJV 无码破解（与 uncensored-leak 同一对
/// 应）。欧美/国产/FC2/排行榜/索引在 MJV 没有对应类目，
/// 不硬凑、回落直接进 MissAV 段或收尾。
const kOnewkToMjvTailCategory = <String, String>{
  'coded': 'content_news/all',
  'unc': 'reducing-mosaic_random/all',
};

/// 尾段回落表二：1wk 分类 → MissAV 分类（回落链末段）。
/// 只列语义明确对应的：排行榜三档与 MissAV 热门三档同
/// 义；'western'/'domestic' 在 MissAV 34 类里没有对应类
/// 目，不在此列（1wk 段取空即收尾，不硬塞）。
const kOnewkToMissavTailCategory = <String, String>{
  'coded': 'release',
  'unc': 'uncensored-leak',
  'fc2': 'fc2',
  'rank:daily': 'today-hot',
  'rank:weekly': 'weekly-hot',
  'rank:monthly': 'monthly-hot',
};

/// 索引下钻的回落供数方：1wk 索引下钻第一页整批取不到
/// 时的替补（站点 id, 索引分类 id, 界面称呼）。只列两
/// 个：TAG 索引 → MJV 类型索引（既有下钻路）；片商索引
/// → MissAV 发行商（既有下钻路）。其余索引类无对应下钻
/// 路，不硬凑。
const kOnewkDrillFallback = <String, (String, String, String)>{
  'idx:coded_tag': ('chaoliu', kMjvGenreIndexTid, 'MJV'),
  'idx:coded_maker': ('missav', 'makers', 'MissAV'),
};
