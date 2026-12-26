part of 'feed_page.dart';

const _kinds = ['post', 'reply', 'repost', 'all'];
const _youtubeId = 'youtube:main';
const _youtubeKinds = ['live', 'video', 'shorts'];
String _number(int n) => '$n'.replaceAllMapped(RegExp(r'\d(?=(\d{3})+$)'), (m) => '${m[0]},');
String _title(String key) {
  if (key.isEmpty) return '—';
  final year = key.substring(0, 4);
  final month = KanoText.monthTitle(int.parse(key.substring(5)));
  return KanoText.langIndex == 3 ? '$month $year' : '$year年$month';
}

class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _ArchiveState();
}

class _ArchiveState extends State<FeedPage> with AutomaticKeepAliveClientMixin {
  final _scroll = ScrollController();
  final _monthMenu = MenuController();
  final _list = GlobalKey();
  final _posts = <KanoPost>[];
  final _repo = KanoRepository.instance;
  PostArchive? _index;
  KanoProfile? _profile;
  Map<String, int> _counts = {};
  Map<String, String> _avatars = {};
  String _account = '', _kind = 'post', _month = '', _until = '';
  String _videoKind = '', _youtubeAvatar = '';
  String _visibleDate = '';
  int _request = 0, _page = 0;
  bool _busy = false, _more = false, _error = false, _offline = false;

  @override
  bool get wantKeepAlive => true;
  KanoPalette get colors => KanoPalette.of(context);
  bool get _isYoutube => _account == _youtubeId;
  bool get _isBili => _index?.bili.contains(_account) ?? false;
  String get _activeKind => _videoKind.isEmpty ? _kind : _videoKind;
  List<String> get _accountsForMenu => _index == null ? const [] : [..._index!.accounts, _youtubeId];
  List<String> get _availableKinds => _isYoutube
      ? _youtubeKinds
      : _isBili
          ? const ['post', 'video']
          : _kinds;
  String get _videoTitle => _index!.name(_account);

  String _label(String kind) {
    if (kind == 'video') return KanoText.ui('kind_video');
    if (kind == 'live' || kind == 'shorts') return KanoText.ui('tab_$kind');
    if (kind == 'post' && _isBili) return KanoText.ui('tab_dynamic');
    return KanoText.ui(kind == 'all' ? 'filter_all' : 'archive_$kind');
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadProfile();
    KanoNotifications.pendingRoute.addListener(_push);
    if (KanoNotifications.pendingRoute.value == 'feed') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _push();
      });
    } else {
      _load();
    }
  }

  Future<void> _loadProfile() async {
    final data = (await _repo.dashboard()).data;
    if (!mounted || data == null) return;
    setState(() {
      _profile = data.profile;
      _youtubeAvatar = data.accountAvatars[_youtubeId] ?? _profile?.avatar ?? '';
    });
  }

  void _push() {
    if (KanoNotifications.pendingRoute.value != 'feed') return;
    KanoNotifications.pendingRoute.value = null;
    if (_kind != 'post') _index = null;
    _kind = 'post';
    _videoKind = '';
    _account = '';
    _load(force: true);
  }

  @override
  void dispose() {
    KanoNotifications.pendingRoute.removeListener(_push);
    _scroll.dispose();
    super.dispose();
  }

  // Use the first visible post rather than the last page fetched for the month label.
  void _onScroll() {
    if (_videoKind.isNotEmpty) return;
    final list = _list.currentContext?.findRenderObject() as RenderSliverList?;
    if (list != null && list.attached) {
      var child = list.firstChild;
      while (child != null &&
          child.hasSize &&
          (list.childScrollOffset(child) ?? 0) + child.size.height <= _scroll.offset) {
        child = list.childAfter(child);
      }
      if (child != null) {
        final i = list.indexOf(child);
        if (i < _posts.length) {
          final date = _date(i);
          if (date != _visibleDate) {
            setState(() {
              _visibleDate = date;
              _month = date.substring(0, 7);
            });
          }
        }
      }
    }
    if (_scroll.position.extentAfter < 300 && !_busy && !_error && _more) _load(append: true);
  }

  String _date(int i) => PostArchive.japan(_posts[i].timeMs).toIso8601String().substring(0, 10);

  Future<void> _load({bool append = false, bool force = false, String month = ''}) async {
    if (_videoKind.isNotEmpty) return;
    final token = ++_request;
    setState(() {
      _busy = true;
      _error = false;
      if (!append) {
        _posts.clear();
        _more = false;
        _page = 0;
        _until = PostArchive.until(month);
        _month = month;
        _visibleDate = '';
        _offline = false;
      }
    });
    if (!append && _scroll.hasClients) _scroll.jumpTo(0);
    if (!append && (_index == null || force)) {
      final response = await _repo.postMonths(_kind, force: force);
      if (!mounted || token != _request) return;
      _index = response.data ?? _index;
      _offline = response.isStale;
      if (_index != null && !_index!.accounts.contains(_account)) _account = '';
    }
    if (!append) {
      _counts = _index?.activity(_account) ?? {};
      _avatars = _index?.avatars ?? {};
      if (_month.isEmpty && _counts.isNotEmpty) _month = _counts.keys.last;
      setState(() {});
    }
    final response = await _repo.postTimeline(
        account: _account, kind: _kind, until: _until, page: _page + 1, force: force);
    if (!mounted || token != _request) return;
    setState(() {
      _busy = false;
      final data = response.data;
      _error = data == null;
      if (data == null) return;
      _offline = _offline || response.isStale;
      _avatars = {..._avatars, ...data.accountAvatars};
      _posts.addAll(data.items);
      _page = data.page;
      _more = data.hasNext && data.items.isNotEmpty;
      if (!append && _posts.isNotEmpty) {
        _visibleDate = _date(0);
        _month = _visibleDate.substring(0, 7);
      }
    });
  }

  Widget _avatar(String id, double size) => KanoAvatar(
        key: ValueKey(id),
        url: id == _youtubeId ? _youtubeAvatar : _index?.avatar(id) ?? '',
        name: id,
        size: size,
        ringWidth: 1.5,
        ringColor: _account == id ? colors.berry : colors.panelBg,
      );

  Widget _accountRow(String id, bool popup) {
    final index = _index!;
    final items = index.activity(id);
    final selected = id == _account;
    final total = items.values.fold(0, (a, b) => a + b);
    final years = items.keys.map((s) => s.substring(0, 4));
    final span = years.isEmpty
        ? ''
        : years.first == years.last
            ? years.first
            : '${years.first}–${years.last}';
    final youtube = id == _youtubeId;
    final platform = youtube
        ? 'youtube'
        : index.bili.contains(id)
            ? 'bilibili'
            : 'x';
    final enabled = id.isEmpty || total > 0 || platform != 'x';
    final avatarSize = popup ? 30.0 : 22.0;
    void choose() {
      if (id == _account) return;
      _account = id;
      if (youtube) {
        _selectKind('live');
        return;
      }
      _videoKind = '';
      if (_isBili && _kind != 'post') {
        _kind = 'post';
        _index = null;
      }
      _load();
    }

    final muted = TextStyle(fontSize: popup ? 12 : 11, color: colors.textSecondary);
    final name = Text(index.name(id),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
            fontSize: 13, fontWeight: FontWeight.w600, color: selected ? colors.berry : colors.textPrimary));
    final count = Text(_number(total), style: muted);
    final content = Row(children: [
      if (popup || (selected && id.isEmpty))
        SizedBox(width: 22, child: selected ? Icon(Icons.check, size: 16, color: colors.berry) : null),
      if (id.isEmpty) ...[
        Flexible(child: name),
        const SizedBox(width: 9),
        Text(span, style: muted),
        const Spacer(),
        count,
      ] else ...[
        Semantics(
          label: platform == 'x' ? 'X' : platform,
          child: KanoBrandMark(kind: platform, size: avatarSize, color: colors.textSecondary),
        ),
        const SizedBox(width: 7),
        _avatar(id, avatarSize),
        const SizedBox(width: 7),
        Expanded(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              name,
              if (span.isNotEmpty) FittedBox(fit: BoxFit.scaleDown, child: Text(span, style: muted)),
              if (!popup && !youtube) count,
            ])),
        if (popup && !youtube) count,
      ],
    ]);
    if (popup) return MenuItemButton(onPressed: enabled ? choose : null, child: content);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      dense: true,
      selected: selected,
      enabled: enabled,
      selectedTileColor: colors.berryWash,
      title: content,
      onTap: choose,
    );
  }

  Widget _accounts() => KanoSurface(
        interactiveGlass: true,
        padding: const EdgeInsets.all(6),
        child: Material(
          type: MaterialType.transparency,
          child: LayoutBuilder(
              builder: (context, box) => Wrap(children: [
                    for (final id in _accountsForMenu)
                      SizedBox(
                          width: id.isEmpty ? box.maxWidth : box.maxWidth / 2, child: _accountRow(id, false)),
                  ])),
        ),
      );

  Widget _map() {
    if (_counts.isEmpty) return const SizedBox.shrink();
    final sorted = _counts.values.toList()..sort();
    final steps = [
      for (final q in [.25, .5, .75]) sorted[((sorted.length - 1) * q).round()]
    ];
    final first = int.parse(_counts.keys.first.substring(0, 4));
    final last = int.parse(_counts.keys.last.substring(0, 4));
    Widget label(String text, bool active) => Text(text,
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.bold : FontWeight.normal,
            color: active ? colors.berry : colors.textSecondary));
    return Column(children: [
      Row(children: [
        const SizedBox(width: 40),
        for (final m in [1, 6, 12]) ...[
          label(KanoText.monthTitle(m), false),
          if (m != 12) const Spacer(),
        ],
        SizedBox(width: 43, child: label('Σ', false)),
      ]),
      const SizedBox(height: 5),
      for (var year = last; year >= first; year--)
        Row(children: [
          SizedBox(width: 40, child: label('$year', _month.startsWith('$year-'))),
          for (var m = 1; m <= 12; m++)
            Expanded(child: _cell('$year-${m.toString().padLeft(2, '0')}', steps)),
          SizedBox(width: 43, child: label(_number(_yearCount(year)), _month.startsWith('$year-'))),
        ]),
    ]);
  }

  Widget _cell(String key, List<int> steps) {
    final n = _counts[key] ?? 0;
    final level = steps.where((s) => n >= s).length;
    return Semantics(
        label: '${_title(key)} · $n',
        selected: _month == key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: n == 0
              ? null
              : () {
                  _load(month: key);
                },
          child: Container(
              height: 17,
              margin: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  color: n == 0
                      ? colors.iconTileBg
                      : colors.berry.withValues(alpha: [.18, .35, .59, .91][level]),
                  border: key == _month ? Border.all(color: colors.textPrimary, width: 1.6) : null)),
        ));
  }

  int _yearCount(int year) =>
      _counts.entries.where((e) => e.key.startsWith('$year-')).fold(0, (sum, e) => sum + e.value);

  Widget _monthPicker(double width) {
    var year = int.parse(_month.substring(0, 4));
    final oldest = int.parse(_counts.keys.first.substring(0, 4));
    final newest = int.parse(_counts.keys.last.substring(0, 4));
    return StatefulBuilder(builder: (context, changeYear) {
      Widget cell(int month) {
        final key = '$year-${month.toString().padLeft(2, '0')}';
        final count = _counts[key] ?? 0;
        final selected = key == _month;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Semantics(
              label: '${_title(key)} · $count',
              selected: selected,
              child: FilledButton.tonal(
                style: FilledButton.styleFrom(
                  backgroundColor: selected ? colors.berry : colors.iconTileBg,
                  foregroundColor: selected ? Colors.white : colors.textPrimary,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: count == 0
                    ? null
                    : () {
                        _monthMenu.close();
                        _load(month: key);
                      },
                child: ExcludeSemantics(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(KanoText.monthTitle(month),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(_number(count), style: const TextStyle(fontSize: 11)),
                ])),
              ),
            ),
          ),
        );
      }

      return SizedBox(
        width: width.clamp(0, 336).toDouble(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              IconButton(
                tooltip: '${year - 1}',
                onPressed: year > oldest ? () => changeYear(() => year--) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                  child: Column(children: [
                Text('$year', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                Text(KanoText.uiFmt('archive_count', _number(_yearCount(year))),
                    style: TextStyle(fontSize: 12, color: colors.textSecondary)),
              ])),
              IconButton(
                tooltip: '${year + 1}',
                onPressed: year < newest ? () => changeYear(() => year++) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ]),
            for (var row = 0; row < 3; row++)
              SizedBox(
                  height: 54,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var col = 1; col <= 4; col++) cell(row * 4 + col),
                  ])),
          ]),
        ),
      );
    });
  }

  String _dayLabel() {
    if (_visibleDate.isEmpty) return '';
    final date = DateTime.parse(_visibleDate);
    final weekday = date.weekday - 1;
    if (KanoText.langIndex == 3) return '${date.day} ${KanoText.weekShort(weekday)}';
    return '${date.day}日${KanoText.langIndex == 2 ? KanoText.weekShort(weekday) : KanoText.weekFull(weekday)}';
  }

  void _selectKind(String kind) {
    if (kind == _activeKind) return;
    if (_youtubeKinds.contains(kind)) {
      setState(() {
        _request++;
        _busy = false;
        _videoKind = kind;
      });
      return;
    }
    _videoKind = '';
    if (kind != _kind) _index = null;
    _kind = kind;
    _load();
  }

  Widget _selector(double width, Widget label, List<Widget> options, {MenuController? controller}) {
    return MenuAnchor(
      controller: controller,
      menuChildren: options,
      builder: (context, menu, _) => _Pill(
        width: width,
        height: _platformBarHeight - 12,
        active: menu.isOpen,
        onTap: () {
          if (menu.isOpen) {
            menu.close();
          } else if (options.isNotEmpty) {
            menu.open();
          }
        },
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: label)),
          Icon(menu.isOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
              size: 15, color: colors.textSecondary),
        ]),
      ),
    );
  }

  Widget _kindButton(String key) {
    final selected = _activeKind == key;
    return _Pill(
      width: KanoText.langIndex >= 2 ? 76 : 68,
      height: _platformBarHeight - 12,
      active: selected,
      onTap: () {
        KanoHaptics.tap();
        _selectKind(key);
      },
      child: GlassGlow(
        glowColor: colors.berry.withValues(alpha: .18),
        glowRadius: .75,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(_label(key),
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? colors.textPrimary : colors.textSecondary)),
          ),
        ),
      ),
    );
  }

  Widget _header(bool wide, double available) {
    if (wide) {
      return Row(children: [
        Expanded(
          flex: 4,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: KanoSectionLabel(
              _videoKind.isNotEmpty
                  ? _videoTitle
                  : '${_title(_month)}   ${KanoText.uiFmt('archive_count', _number(_counts[_month] ?? 0))}',
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 5,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: _availableKinds.map(_kindButton).toList(),
            ),
          ),
        ),
      ]);
    }
    final accounts = _accountsForMenu;
    final handles = _account.isEmpty ? accounts.skip(1).take(3).toList() : [_account];
    final buttonWidth = (available * .24).clamp(65.0, 86.0);
    final accountWidth = _account.isEmpty ? buttonWidth : 58.0;
    final style = TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: colors.textPrimary);
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      _selector(
          accountWidth,
          handles.isEmpty
              ? Icon(Icons.person_outline, size: 20, color: colors.textSecondary)
              : _account.isNotEmpty
                  ? _avatar(_account, 28)
                  : SizedBox(
                      width: 25 + 14.0 * (handles.length - 1),
                      height: 25,
                      child: Stack(children: [
                        for (var i = 0; i < handles.length; i++)
                          Positioned(left: 14.0 * i, child: _avatar(handles[i], 25)),
                      ])),
          [
            for (final id in accounts)
              SizedBox(width: available.clamp(0, 300).toDouble(), child: _accountRow(id, true)),
          ]),
      if (_videoKind.isNotEmpty)
        Expanded(child: Text(_videoTitle, textAlign: TextAlign.center, style: style))
      else
        _selector(
            available - buttonWidth - accountWidth - 12,
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_title(_month), style: style),
              if (_visibleDate.isNotEmpty) ...[
                const SizedBox(width: 5),
                Text(_dayLabel(), style: TextStyle(fontSize: 12, color: colors.textSecondary)),
              ],
            ]),
            [
              if (_counts.isNotEmpty && _month.isNotEmpty) _monthPicker(available),
            ],
            controller: _monthMenu),
      _selector(buttonWidth, Text(_label(_activeKind), style: style), [
        for (final k in _availableKinds)
          MenuItemButton(
            onPressed: () => _selectKind(k),
            leadingIcon: _activeKind == k ? Icon(Icons.check, size: 16, color: colors.berry) : null,
            child: Text(_label(k)),
          ),
      ]),
    ]);
  }

  Widget _entry(int i, bool wide) {
    final day = _date(i);
    final first = i == 0 || day != _date(i - 1);
    final weekday = PostArchive.japan(_posts[i].timeMs).weekday - 1;
    final card = KanoPostCard(
      key: ValueKey('${_posts[i].id}:$i'),
      post: _posts[i],
      profile: _profile,
      accountAvatars: _avatars,
      slot: i,
    );
    final date = [
      Text('${int.parse(day.substring(8))}',
          style: TextStyle(
              fontSize: wide ? 27 : 14,
              height: 1.15,
              color: colors.textPrimary,
              fontWeight: FontWeight.bold)),
      if (!wide) const SizedBox(width: 6),
      Text(KanoText.langIndex >= 2 ? KanoText.weekShort(weekday) : KanoText.weekFull(weekday),
          style: TextStyle(color: colors.textSecondary, fontSize: 12)),
      if (day.endsWith('12-24')) ...[
        if (!wide) const SizedBox(width: 6),
        Icon(Icons.cake_outlined, size: 15, color: colors.berry),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(top: _cardGap),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                  width: 64,
                  child: first
                      ? Padding(
                          padding: const EdgeInsets.only(right: 15),
                          child: Column(children: date),
                        )
                      : null),
              Expanded(child: card),
            ])
          : Column(children: [
              if (first)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child:
                      Row(children: [...date, const SizedBox(width: 10), const Expanded(child: Divider())]),
                ),
              card,
            ]),
    );
  }

  Widget _footer() {
    if (_error) {
      return FeedFailed(
          onRetry: () =>
              _load(append: _page > 0, force: true, month: _until.isEmpty ? '' : _until.substring(0, 7)));
    }
    if (_posts.isEmpty) {
      if (_busy) return const FeedXSkeletonCard();
      return FeedMediaEmpty(text: KanoText.ui('feed_empty_account'));
    }
    return FeedMoreRow(hasMore: _more, loading: _busy, onMore: () => _load(append: true));
  }

  Widget _timeline(bool wide) => Column(children: [
        SizedBox(
            height: _filterBarHeight,
            child: Center(
                child: LayoutBuilder(
              builder: (context, box) => _header(wide, box.maxWidth),
            ))),
        if (_videoKind.isEmpty && _offline) _OfflineHint(text: KanoText.ui('feed_offline_snapshot')),
        if (_index == null && !_busy && !_error) FeedFailed(onRetry: () => _load(force: true)),
        if (_videoKind.isNotEmpty)
          Expanded(
              child: PlatformFeedPage._videos(
            _isYoutube ? _Platform.youtube : _Platform.bilibili,
            _videoKind,
            key: ValueKey('$_account:$_videoKind'),
          ))
        else
          Expanded(
              child: RefreshIndicator(
            color: colors.berry,
            onRefresh: () => _load(force: true),
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverList.builder(
                    key: _list, itemCount: _posts.length, itemBuilder: (_, i) => _entry(i, wide)),
                SliverToBoxAdapter(
                    child: Padding(padding: const EdgeInsets.only(top: 12, bottom: 168), child: _footer())),
              ],
            ),
          )),
      ]);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 840;
      return Center(
          child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Padding(
          padding: EdgeInsets.fromLTRB(_pagePadding, wide ? KanoGap.page : 4, _pagePadding, 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (wide) ...[
              SizedBox(
                  width: box.maxWidth < 1020 ? 276 : 312,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 5, bottom: 168),
                    child: Column(children: [
                      if (_index != null) _accounts(),
                      const SizedBox(height: KanoGap.section),
                      if (_videoKind.isEmpty && _counts.isNotEmpty)
                        KanoSurface(interactiveGlass: true, padding: const EdgeInsets.all(8), child: _map()),
                    ]),
                  )),
              SizedBox(width: box.maxWidth < 1020 ? 24 : 48),
            ],
            Expanded(child: _timeline(wide)),
          ]),
        ),
      ));
    });
  }
}
