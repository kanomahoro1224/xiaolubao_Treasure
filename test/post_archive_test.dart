import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassGlow;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kafuno_music/features/feed/feed_page.dart';
import 'package:kafuno_music/features/feed/feed_tiles.dart';
import 'package:kafuno_music/features/feed/kano_post_card.dart';
import 'package:kafuno_music/features/home/home_page.dart';
import 'package:kafuno_music/features/kano/presentation/kano_glass_backdrop.dart';
import 'package:kafuno_music/features/kano/presentation/kano_brand_mark.dart';
import 'package:kafuno_music/features/kano/presentation/kano_image.dart';
import 'package:kafuno_music/features/kano/data/kano_cache.dart';
import 'package:kafuno_music/features/kano/data/kano_client.dart';
import 'package:kafuno_music/features/kano/domain/kano_models.dart';
import 'package:kafuno_music/features/kano/domain/kano_text.dart';

void main() {
  final index = {
    'accounts': {
      'x': ['Kano', 'Other', 'Hidden'],
      'bilibili': ['42']
    },
    'months': [
      {
        'month': '2024-02',
        'total': 2,
        'accountCounts': {'kano': 2}
      },
      {
        'month': '2026-12',
        'total': 9,
        'accountCounts': {'kano': 7, '42': 2}
      },
    ],
  };
  test('归档统计区分全部、混合大小写和零记录账号，按日本时间计算月份', () {
    final data = PostArchive.fromJson(index);
    expect(data.accounts, ['', 'Kano', 'Other', '42', 'Hidden']);
    expect(data.activity(''), {'2024-02': 2, '2026-12': 9});
    expect(data.activity('Kano'), {'2024-02': 2, '2026-12': 7});
    expect(data.activity('Hidden'), isEmpty);
    expect(PostArchive.until('2024-02'), '2024-02-29');
    expect(PostArchive.until('2026-12'), '2026-12-31');
    expect(PostArchive.japan(DateTime.utc(2026, 11, 30, 15).millisecondsSinceEpoch).month, 12);
  });

  testWidgets('手机下拉、平板侧栏和月份、类型、账号筛选', (tester) async {
    KanoText.overrideLangIndex(0);
    SharedPreferences.setMockInitialValues({});
    for (final kind in ['post', 'reply', 'repost', 'all']) {
      final months = kind == 'reply'
          ? [
              {
                'month': '2026-12',
                'total': 7,
                'accountCounts': {'kano': 7}
              }
            ]
          : index['months'];
      await KanoCache.write('posts:months:$kind', jsonEncode({...index, 'months': months}));
    }
    Future<void> seed(String key, String body, String date) => KanoCache.write(
        key,
        jsonEncode({
          'page': 1,
          'items': [
            {'id': '1', 'text': body, 'publishedAt': date, 'source': 'x', 'accountHandle': 'Kano'},
            {'id': '2', 'text': '同日', 'publishedAt': date, 'source': 'x', 'accountHandle': 'Kano'},
          ]
        }));
    await seed('posts:timeline:post:::1', '动态正文', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:post::Kano:1', '仅主账号', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:post::42:1', '仅哔哩哔哩', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:post:2024-02-29:Kano:1', '二月记录', '2024-02-29T00:00:00Z');
    await seed('posts:timeline:post:2026-12-31:Kano:1', '仅主账号', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:reply::Kano:1', '回复正文', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:repost::Kano:1', '转发正文', '2026-12-24T01:00:00Z');
    await seed('posts:timeline:all::Kano:1', '全部正文', '2026-12-24T01:00:00Z');
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(360, 760));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FeedPage())));
    await tester.pumpAndSettle();
    expect(find.text('动态正文', findRichText: true), findsOneWidget);
    expect(find.byType(KanoPostCard), findsNWidgets(2));
    expect(find.byType(FeedMoreRow), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    expect(tester.getRect(find.byType(Divider)).bottom,
        lessThan(tester.getRect(find.byType(KanoPostCard).first).top));
    expect(tester.getRect(find.byType(KanoPostCard).first).width, greaterThan(310));
    expect(find.byIcon(Icons.cake_outlined), findsOneWidget);
    expect(find.text('全部账号'), findsNothing);
    await tester.tapAt(const Offset(43, 32));
    await tester.pumpAndSettle();
    expect(find.text('全部账号'), findsOneWidget);
    void checkPlatforms(Type rowType) {
      for (final item in {'@Kano': 'x', '鹿乃ちゃん': 'bilibili', '@Hidden': 'x', '鹿乃': 'youtube'}.entries) {
        final row = find.widgetWithText(rowType, item.key);
        final brand = find.descendant(of: row, matching: find.byType(KanoBrandMark));
        final avatar = find.descendant(of: row, matching: find.byType(KanoAvatar));
        expect(tester.widget<KanoBrandMark>(brand).kind, item.value);
        expect(tester.getRect(brand).right, lessThan(tester.getRect(avatar).left));
        expect(tester.getCenter(brand).dy, tester.getCenter(avatar).dy);
      }
      expect(find.descendant(of: find.widgetWithText(rowType, '全部账号'), matching: find.byType(KanoBrandMark)),
          findsNothing);
    }

    checkPlatforms(MenuItemButton);
    await tester.tap(find.widgetWithText(MenuItemButton, '@Kano'));
    await tester.pumpAndSettle();
    expect(find.text('仅主账号', findRichText: true), findsOneWidget);
    Finder selectedAvatar() => find.byWidgetPredicate((w) => w is KanoAvatar && w.size == 28);
    expect(tester.widget<KanoAvatar>(selectedAvatar()).name, 'Kano');
    await tester.tap(selectedAvatar());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '鹿乃ちゃん'));
    await tester.pumpAndSettle();
    expect(tester.widget<KanoAvatar>(selectedAvatar()).name, '42');
    expect(find.text('仅哔哩哔哩', findRichText: true), findsOneWidget);
    await tester.tap(find.text('动态'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNWidgets(2));
    expect(find.widgetWithText(MenuItemButton, '投稿'), findsOneWidget);
    expect(find.widgetWithText(MenuItemButton, '回复'), findsNothing);
    await tester.tap(find.widgetWithText(MenuItemButton, '动态'));
    await tester.pumpAndSettle();
    await tester.tap(selectedAvatar());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '全部账号'));
    await tester.pumpAndSettle();
    expect(selectedAvatar(), findsNothing);
    expect(find.byWidgetPredicate((w) => w is KanoAvatar && w.size == 25), findsNWidgets(3));
    await tester.tapAt(const Offset(43, 32));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '@Kano'));
    await tester.pumpAndSettle();
    expect(find.text('24日周四'), findsOneWidget);
    await tester.tap(find.text('2026年12月'));
    await tester.pumpAndSettle();
    expect(find.text('共 7 条'), findsOneWidget);
    expect(find.byType(FilledButton), findsNWidgets(12));
    expect(tester.getCenter(find.text('1月')).dy, tester.getCenter(find.text('4月')).dy);
    expect(tester.getCenter(find.text('1月')).dx, tester.getCenter(find.text('5月')).dx);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '1月')).onPressed, isNull);
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();
    expect(find.text('共 0 条'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();
    expect(find.text('共 2 条'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('2024年2月 · 2'));
    await tester.pumpAndSettle();
    expect(find.text('二月记录', findRichText: true), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1172, 890));
    await tester.pumpAndSettle();
    expect(find.text('全部账号'), findsOneWidget);
    checkPlatforms(ListTile);
    expect(find.textContaining('共 2 条'), findsOneWidget);
    final types = ['动态', '回复', '转发', '全部'];
    Rect? previous;
    for (final label in types) {
      final bounds = tester.getRect(find.widgetWithText(KanoGlassLayer, label));
      expect(tester.getCenter(find.text(label)), bounds.center);
      if (previous != null) expect(bounds.left - previous.right, closeTo(8, .01));
      previous = bounds;
      expect(find.widgetWithText(GlassGlow, label), findsOneWidget);
      expect(find.widgetWithText(AnimatedScale, label), findsOneWidget);
      expect(tester.getCenter(find.text(label)).dy, tester.getCenter(find.text(types.first)).dy);
    }
    expect(find.byType(Divider), findsNothing);
    expect(tester.getRect(find.text('29')).right,
        lessThan(tester.getRect(find.byType(KanoPostCard).first).left));
    await tester.tap(find.bySemanticsLabel('2026年12月 · 7'));
    await tester.pumpAndSettle();
    expect(find.text('仅主账号', findRichText: true), findsOneWidget);
    const touch = Offset(10, 12);
    // 头像也会画圆，只匹配触点上的叠加光斑。
    final spotlight = paints
      ..something((method, args) =>
          method == #drawCircle && args.first == touch && (args.last as Paint).blendMode == BlendMode.plus);
    for (final label in ['全部账号', 'Σ', '回复']) {
      final glow = tester.renderObject<RenderBox>(find.widgetWithText(GlassGlow, label));
      final press = await tester.startGesture(glow.localToGlobal(touch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(glow, spotlight, reason: label);
      await press.cancel();
      await tester.pumpAndSettle();
      expect(glow, isNot(spotlight), reason: label);
      expect(find.text('仅主账号', findRichText: true), findsOneWidget);
    }
    await tester.binding.setSurfaceSize(const Size(1015, 320));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.text('全部账号')).dy;
    await tester.drag(find.text('全部账号'), const Offset(0, -85));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('全部账号')).dy, lessThan(before));
    expect(find.text('仅主账号', findRichText: true), findsOneWidget);
    for (final label in ['回复', '转发', '全部', '动态']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text(label == '动态' ? '仅主账号' : '$label正文', findRichText: true), findsOneWidget);
      expect(find.textContaining('共 7 条'), findsOneWidget);
      expect(find.byType(MenuItemButton), findsNothing);
    }
    await tester.binding.setSurfaceSize(const Size(1015, 800));
    await tester.pumpAndSettle();
    await tester.tap(find.text('回复'));
    await tester.pumpAndSettle();
    // 回复中 B 站计数为零，也应能选中并自动回到该账号的动态。
    await tester.tap(find.widgetWithText(ListTile, '鹿乃ちゃん'));
    await tester.pumpAndSettle();
    expect(find.text('仅哔哩哔哩'), findsOneWidget);
    expect(find.text('回复'), findsNothing);
    expect(find.text('转发'), findsNothing);
    await tester.tap(find.widgetWithText(GlassGlow, '投稿'));
    await tester.pumpAndSettle();
    expect(find.byType(PlatformFeedPage), findsOneWidget);
    expect(find.byType(KanoPostCard), findsNothing);
    expect(find.text('Σ'), findsNothing);
    await tester.tap(find.widgetWithText(GlassGlow, '动态'));
    await tester.pumpAndSettle();
    expect(find.text('仅哔哩哔哩'), findsOneWidget);
    expect(find.text('Σ'), findsOneWidget);
  });

  testWidgets('同一账号菜单切到 YouTube，平板按直播、投稿、Shorts 切换后可返回动态', (tester) async {
    KanoText.overrideLangIndex(0);
    SharedPreferences.setMockInitialValues({});
    KanoClient.instance.clearMemory();
    await KanoCache.clear();
    await KanoCache.write(
        'posts:months:post',
        jsonEncode({
          'accounts': {
            'x': ['kano_2525']
          },
          'months': [
            {
              'month': '2026-12',
              'total': 1,
              'accountCounts': {'kano_2525': 1}
            }
          ],
        }));
    await KanoCache.write(
        'posts:timeline:post:::1',
        jsonEncode({
          'items': [
            {
              'id': 'one',
              'text': '原动态',
              'source': 'x',
              'accountHandle': 'kano_2525',
              'publishedAt': '2026-12-20T10:00:00Z'
            }
          ],
        }));
    await KanoCache.write(
        'dashboard',
        jsonEncode({
          'profile': {'displayName': '鹿乃まほろ', 'xUrl': 'https://x.com/kano_2525'},
          'videos': [
            {'id': '1', 'source': 'youtube', 'kind': 'stream', 'title': '直播条目'},
            {'id': '2', 'source': 'youtube', 'kind': 'upload', 'title': '投稿条目'},
            {'id': '3', 'source': 'youtube', 'kind': 'stream', 'isShort': true, 'title': '短视频条目'},
            {'id': '4', 'source': 'bilibili', 'kind': 'upload', 'title': '其他平台条目'},
          ]
        }));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(360, 780));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FeedPage())));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(KanoPostCard, '鹿乃'), findsOneWidget);
    expect(find.text('鹿乃まほろ'), findsNothing);
    await tester.tapAt(const Offset(40, 28));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, '鹿乃'), findsNWidgets(2));
    final youtube = find.byWidgetPredicate((w) => w is KanoBrandMark && w.kind == 'youtube');
    await tester.tap(find.ancestor(of: youtube, matching: find.byType(MenuItemButton)));
    await tester.pumpAndSettle();
    expect(find.text('鹿乃'), findsOneWidget);
    expect(find.text('直播条目'), findsOneWidget);
    expect(find.text('短视频条目'), findsNothing);
    expect(find.text('原动态'), findsNothing);
    await tester.binding.setSurfaceSize(const Size(840, 740));
    await tester.pumpAndSettle();
    for (final item in {'投稿': '投稿条目', 'Shorts': '短视频条目', '直播': '直播条目'}.entries) {
      await tester.tap(find.widgetWithText(GlassGlow, item.key));
      await tester.pumpAndSettle();
      expect(find.text(item.value), findsOneWidget);
      expect(find.text('其他平台条目'), findsNothing);
      expect(find.text('转发'), findsNothing);
    }
    await tester.tap(find.text('全部账号'));
    await tester.pumpAndSettle();
    expect(find.text('原动态'), findsOneWidget);
    expect(find.text('回复'), findsOneWidget);
    expect(find.text('Shorts'), findsNothing);
  });

  testWidgets('回复上方展示原帖作者、账号、日时和可复制的全文，回复独立切换翻译', (tester) async {
    KanoText.overrideLangIndex(0);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final parentText = List.filled(6, '原帖正文').join('\n');
    final post = KanoPost.fromJson({
      'kind': 'reply',
      'accountHandle': '_Kanotic',
      'source': 'x',
      'publishedAt': '2026-12-26T03:33:00Z',
      'text': '@Artist おめでとう @friend',
      'translations': {
        'zh-CN': {'text': '@artist 生日快乐 @friend'}
      },
      'replyTo': {
        'authorHandle': 'Artist',
        'authorName': '作者名称',
        'publishedAt': '2026-12-25T15:05:00Z',
        'text': parentText,
      },
      'quote': {'authorName': '另一条引用', 'authorHandle': 'quoted', 'text': '独立引用内容'}
    });
    await tester.binding.setSurfaceSize(const Size(320, 780));
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: SingleChildScrollView(child: KanoPostCard(post: post)))));
    await tester.pumpAndSettle();
    expect(find.text('@Artist'), findsOneWidget);
    expect(find.textContaining('12.26 00:05'), findsOneWidget);
    expect(find.text('12:33'), findsOneWidget);
    expect(tester.widget<Text>(find.text(parentText)).maxLines, isNull);
    expect(find.widgetWithText(SelectionArea, parentText), findsOneWidget);
    expect(tester.getCenter(find.text('作者名称')).dy, lessThan(tester.getCenter(find.text(parentText)).dy));
    expect(tester.getRect(find.text(parentText)).bottom, lessThan(tester.getRect(find.text('鹿乃桜帆')).top));
    expect(find.text('生日快乐 @friend'), findsOneWidget);
    expect(find.text('独立引用内容'), findsOneWidget);
    await tester.tap(find.text(KanoText.ui('feed_show_original')));
    await tester.pumpAndSettle();
    expect(find.text('おめでとう @friend'), findsOneWidget);
    expect(find.text(parentText), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1172, 890));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byType(KanoAvatar).first).dx,
        tester.getCenter(find.byType(KanoAvatar).last).dx);
  });

  testWidgets('旧回复保留可识别的对象，不伪造缺失原文，也不把普通提及当作回复', (tester) async {
    KanoText.overrideLangIndex(0);
    Future<void> show(Map<String, dynamic> raw) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: KanoPostCard(post: KanoPost.fromJson(raw)))));
      await tester.pumpAndSettle();
    }

    await show({
      'kind': 'reply',
      'replyTo': {'authorHandle': 'hechima10040', 'unavailable': true, 'text': null},
      'text': '笑'
    });
    expect(find.text('回复 @hechima10040'), findsOneWidget);
    expect(find.text('笑'), findsOneWidget);
    expect(find.textContaining('1970'), findsNothing);
    await show({'kind': 'reply', 'replyTo': null, 'text': '@old_name 旧回复'});
    expect(find.text('回复 @old_name'), findsOneWidget);
    expect(find.text('旧回复'), findsOneWidget);
    await show({'kind': 'post', 'replyToStatusId': '1', 'text': '@old_name 普通动态'});
    expect(find.text('回复 @old_name'), findsNothing);
    expect(find.text('@old_name 普通动态'), findsOneWidget);
  });

  testWidgets('动态卡片保留昵称、平台和长文本，只有跳转按钮打开原帖', (tester) async {
    KanoText.overrideLangIndex(0);
    var opens = 0;
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 720));
    final original = List.filled(16, '原文').join('\n');
    final translated = List.filled(16, '译文').join('\n');
    final post = KanoPost.fromJson({
      'id': '42',
      'accountHandle': '_Kanotic',
      'source': 'x',
      'url': 'https://x.com/_Kanotic/status/42',
      'text': original,
      'publishedAt': '2026-12-24T10:00:00Z',
      'translations': {
        'zh-CN': {'text': translated}
      },
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: KanoPostCard(
          post: post,
          onOpen: () {
            opens++;
          }),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('鹿乃桜帆'), findsOneWidget);
    expect(find.textContaining('@_Kanotic'), findsNothing);
    final logo = find.byType(KanoBrandMark);
    final avatar = find.byType(KanoAvatar);
    final open = find.byTooltip('打开原帖');
    expect(tester.widget<KanoBrandMark>(logo).kind, 'x');
    expect(tester.getRect(logo).right, lessThan(tester.getRect(avatar).left));
    expect(tester.getSize(logo), tester.getSize(avatar));
    expect(tester.getCenter(logo).dy, tester.getCenter(avatar).dy);
    expect(tester.getRect(open).left, greaterThan(tester.getRect(avatar).right));
    expect(tester.widget<Text>(find.text(translated)).maxLines, isNull);
    await tester.tap(find.text(translated));
    await tester.tap(avatar);
    await tester.tap(find.text(KanoText.ui('feed_show_original')));
    await tester.pumpAndSettle();
    expect(find.text(original), findsOneWidget);
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea)).selectableRegion;
    region.selectAll();
    await tester.pump();
    region.contextMenuButtonItems.firstWhere((item) => item.type == ContextMenuButtonType.copy).onPressed!();
    await tester.pumpAndSettle();
    expect(clipboard, original);
    expect(opens, 0);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(opens, 1);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: KanoPostCard(
      post: KanoPost.fromJson({'accountHandle': '42', 'source': 'bilibili', 'text': '哔哩哔哩'}),
    ))));
    await tester.pumpAndSettle();
    expect(tester.widget<KanoBrandMark>(logo).kind, 'bilibili');
    expect(find.byIcon(Icons.arrow_outward_rounded), findsNothing);
  });

  testWidgets('归档复用原有骨架、失败重试、离线提示和加载更多', (tester) async {
    KanoText.overrideLangIndex(0);
    SharedPreferences.setMockInitialValues({});
    KanoClient.instance.clearMemory();
    await KanoCache.clear();
    await KanoCache.write('posts:months:post', jsonEncode(index));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FeedPage())));
    expect(find.byType(FeedXSkeletonCard), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(FeedFailed), findsOneWidget);
    Future<void> seed(int page) => KanoCache.write(
        'posts:timeline:post:::$page',
        jsonEncode({
          'page': page,
          'hasNext': page == 1,
          'items': [
            {
              'id': '$page',
              'text': '第 $page 页',
              'source': page == 1 ? 'x' : 'bilibili',
              'accountHandle': page == 1 ? 'Kano' : '42',
              'publishedAt': '2026-12-24T10:00:00Z'
            },
          ],
        }));
    await seed(1);
    await tester.tap(find.text(KanoText.ui('feed_retry')));
    await tester.pumpAndSettle();
    expect(find.text(KanoText.ui('feed_offline_snapshot')), findsOneWidget);
    expect(find.byType(FeedMoreRow), findsOneWidget);
    await tester.tap(find.text(KanoText.ui('feed_load_more')));
    await tester.pumpAndSettle();
    expect(find.text('第 1 页'), findsOneWidget);
    expect(find.byType(FeedFailed), findsOneWidget);
    await seed(2);
    await tester.tap(find.text(KanoText.ui('feed_retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('第 1 页'), findsOneWidget);
    expect(find.text('第 2 页'), findsOneWidget);
    expect(find.widgetWithText(KanoPostCard, '鹿乃ちゃん'), findsOneWidget);
    expect(
        tester.widgetList<KanoBrandMark>(find.byType(KanoBrandMark)).map((w) => w.kind), ['x', 'bilibili']);
    expect(find.byType(Divider), findsOneWidget);
    expect(find.text(KanoText.ui('feed_reached_end')), findsOneWidget);
  });

  testWidgets('官方链接使用同一行里的品牌图标和文字，窄屏换行', (tester) async {
    KanoText.overrideLangIndex(0);
    SharedPreferences.setMockInitialValues({});
    KanoClient.instance.clearMemory();
    await KanoCache.write(
        'dashboard',
        jsonEncode({
          'resources': [
            {'title': 'YouTube / sub', 'url': 'https://youtube.com', 'detail': '频道说明'},
            {'title': 'TwitCasting', 'url': 'https://twitcasting.tv'},
            {'title': 'NicoNico / mylist', 'url': 'https://www.nicovideo.jp'},
          ],
        }));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(390, 1000));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomePage())));
    await tester.pumpAndSettle();
    final first = find.text('YouTube / sub');
    final second = find.text('TwitCasting');
    final third = find.text('NicoNico / mylist');
    expect(find.text('频道说明'), findsNothing);
    expect(tester.getCenter(third).dy, greaterThan(tester.getCenter(first).dy));
    await tester.binding.setSurfaceSize(const Size(1100, 1000));
    await tester.pumpAndSettle();
    expect(tester.getCenter(first).dy, tester.getCenter(second).dy);
    expect(tester.getCenter(first).dy, tester.getCenter(third).dy);
    expect(tester.widgetList<KanoBrandMark>(find.byType(KanoBrandMark)).map((w) => w.kind),
        containsAll(['youtube', 'stream', 'niconico']));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('滚动跨月更新头部，手机和平板四语无溢出', (tester) async {
    KanoText.overrideLangIndex(0);
    SharedPreferences.setMockInitialValues({});
    await KanoCache.write('posts:months:all', jsonEncode(index));
    await KanoCache.write(
        'posts:timeline:all:::1',
        jsonEncode({
          'items': [
            for (var i = 0; i < 22; i++)
              {
                'id': '$i',
                'text': 'Post $i',
                'source': 'x',
                'accountHandle': 'Kano',
                'publishedAt': i < 5 ? '2026-12-24T10:00:00Z' : '2024-02-01T00:00:00Z',
              }
          ]
        }));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 635));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FeedPage())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('动态'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('2026年12月'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -770));
    await tester.pumpAndSettle();
    expect(find.text('2024年2月'), findsOneWidget);
    for (var i = 1; i < 4; i++) {
      KanoText.overrideLangIndex(i);
      await tester.binding.setSurfaceSize(Size(320.0 + i, 635));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(40, 28));
      await tester.pumpAndSettle();
      expect(find.text(KanoText.ui('archive_accounts')), findsOneWidget);
      await tester.tapAt(const Offset(40, 28));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(Size(840.0, 720.0 + i));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      Rect? previous;
      for (final key in ['archive_post', 'archive_reply', 'archive_repost', 'filter_all']) {
        final label = KanoText.ui(key);
        final bounds = tester.getRect(find.widgetWithText(KanoGlassLayer, label));
        if (previous != null) expect(bounds.left, greaterThan(previous.right));
        expect((tester.getCenter(find.text(label)) - bounds.center).distance, lessThan(.01));
        previous = bounds;
      }
    }
    KanoText.overrideLangIndex(0);
  });
}
