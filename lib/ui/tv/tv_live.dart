import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../domain/catalog_preferences.dart';
import '../../player/nova_player.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import 'tv_widgets.dart';
import '../widgets/search_field.dart';
import '../widgets/live_guide_hud.dart';
import '../widgets/channel_logo.dart';
import '../widgets/channel_programme.dart';
import '../widgets/live_channel_grid.dart';
import '../../player/tv_channel_panel.dart';

class TvLive extends StatefulWidget {
  const TvLive({
    super.key,
    required this.controller,
    this.nativeReady = true,
    this.initialChannelId,
  });
  final AppController controller;
  final bool nativeReady;
  final String? initialChannelId;
  @override
  State<TvLive> createState() => TvLiveState();
}

class TvLiveState extends State<TvLive> {
  bool _watching = true;
  bool _playerMounted = false;
  bool _gridPlayerOpen = false;
  bool handleBack() {
    if (!_playerMounted) return false;
    _back.value++;
    return true;
  }

  final _fullscreen = ValueNotifier<int>(0);
  final _back = ValueNotifier<int>(0);
  final _search = TextEditingController();
  final _firstChannelFocus = FocusNode(debugLabel: 'TV first channel');
  bool _initialFocusRequested = false;
  ScrollController? _channelScroll;
  String? _entryFocusId;
  late String? _selectedId = widget.initialChannelId;
  String? _category;
  List<MediaItem>? _catalogInput;
  List<MediaItem> _allChannels = const [];
  final _channelsById = <String, MediaItem>{};
  List<String> _categories = const [];
  List<TvChannelOption> _channelChoices = const [];
  List<MediaItem>? _filterInput;
  String? _filterCategory;
  String? _filterQuery;
  List<MediaItem> _filteredChannels = const [];

  String? _currentProgramme(String id) {
    final channel = _channelsById[id];
    if (channel == null) return null;
    final now = DateTime.now();
    return widget.controller
        .guideFor(channel)
        .where(
          (programme) =>
              !programme.start.isAfter(now) && programme.end.isAfter(now),
        )
        .firstOrNull
        ?.title;
  }

  void _requestChannelGuide(String id) {
    final source = _channelsById[id]?.sourceId;
    if (source != null) unawaited(widget.controller.sources?.ensureEpg(source));
  }

  void _ensureCatalog() {
    final visible = widget.controller.items;
    if (identical(visible, _catalogInput)) return;
    _catalogInput = visible;
    _allChannels = visible
        .where((item) => item.kind == MediaKind.live)
        .toList(growable: false);
    _channelsById
      ..clear()
      ..addEntries(_allChannels.map((item) => MapEntry(item.id, item)));
    _categories = _allChannels.map((item) => item.category).toSet().toList();
    _channelChoices = [
      for (final item in _allChannels)
        TvChannelOption(
          id: item.id,
          title: item.title,
          category: item.category,
          logoUrl: widget.controller.posterFor(item),
        ),
    ];
  }

  @override
  void dispose() {
    _channelScroll?.dispose();
    _fullscreen.dispose();
    _back.dispose();
    _search.dispose();
    _firstChannelFocus.dispose();
    super.dispose();
  }

  void _change(
    List<MediaItem> channels,
    MediaItem selected,
    int delta,
    ValueChanged<MediaItem>? onChannelChanged,
  ) {
    final index = channels.indexWhere((c) => c.id == selected.id);
    final next = index + delta;
    if (index >= 0 && next >= 0 && next < channels.length) {
      final channel = channels[next];
      if (onChannelChanged != null && channel.mediaUrl?.isNotEmpty != true)
        return;
      _selectChannel(channel);
      onChannelChanged?.call(channel);
    }
  }

  void _selectChannel(MediaItem channel) {
    setState(() {
      _selectedId = channel.id;
      _watching = true;
    });
    widget.controller.recordProgress(
      channel.id,
      WatchProgress(
        positionSeconds: 0,
        durationSeconds: 0,
        lastWatched: DateTime.now(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (_, bounds) => _buildLive(bounds.maxWidth));

  Widget _player(
    MediaItem selected,
    List<MediaItem> channels, {
    VoidCallback? onClose,
    ValueChanged<MediaItem>? onChannelChanged,
  }) {
    final app = widget.controller;
    return NovaPlayer(
      key: const ValueKey('tv-live-player'),
      television: true,
      pictureInPicture: false,
      touchGestures: false,
      handleBackInternally: onClose != null,
      uri: selected.mediaUrl!,
      title: selected.title,
      isLive: true,
      liveGuideBuilder: (compact) =>
          LiveGuideHud(controller: app, channel: selected, compact: compact),
      fullscreenRequests: onClose == null ? _fullscreen : null,
      backRequests: onClose == null ? _back : null,
      onClose:
          onClose ??
          () {
            setState(() => _watching = false);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _firstChannelFocus.requestFocus();
              }
            });
          },
      initialVolume: app.settings.volume,
      reconnectEnabled: app.settings.reconnectEnabled,
      reconnectAttempts: app.settings.reconnectAttempts,
      reconnectDelaySeconds: app.settings.reconnectDelaySeconds,
      onPreviousChannel: () =>
          _change(channels, selected, -1, onChannelChanged),
      onNextChannel: () => _change(channels, selected, 1, onChannelChanged),
      channelChoices: _channelChoices,
      channelProgrammeFor: _currentProgramme,
      channelGuideChanges: app,
      onChannelGuideRequested: _requestChannelGuide,
      selectedChannelId: selected.id,
      onSelectChannel: (id) {
        final channel = _channelsById[id];
        if (channel != null &&
            (onChannelChanged == null ||
                channel.mediaUrl?.isNotEmpty == true)) {
          if (onChannelChanged == null) {
            _category = channel.category;
            _search.clear();
          }
          _selectChannel(channel);
          onChannelChanged?.call(channel);
        }
      },
    );
  }

  Future<void> _openGridChannel(
    MediaItem channel,
    List<MediaItem> channels,
  ) async {
    if (_gridPlayerOpen ||
        !widget.nativeReady ||
        channel.mediaUrl?.isNotEmpty != true)
      return;
    _gridPlayerOpen = true;
    _selectChannel(channel);
    try {
      await showLiveChannelPlayer(
        context,
        widget.controller,
        channel,
        (selected, change, close) => _player(
          selected,
          channels,
          onClose: close,
          onChannelChanged: change,
        ),
      );
    } finally {
      _gridPlayerOpen = false;
    }
  }

  Widget _buildLive(double width) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final app = widget.controller;
      _ensureCatalog();
      final all = _allChannels;
      if (_category != null && !_categories.contains(_category)) {
        _category = null;
      }
      final query = _search.text.trim().toLowerCase();
      if (!identical(_filterInput, all) ||
          _filterCategory != _category ||
          _filterQuery != query) {
        _filterInput = all;
        _filterCategory = _category;
        _filterQuery = query;
        _filteredChannels = _category == null && query.isEmpty
            ? all
            : all
                  .where(
                    (item) =>
                        (_category == null || item.category == _category) &&
                        (query.isEmpty ||
                            item.title.toLowerCase().contains(query)),
                  )
                  .toList(growable: false);
      }
      final channels = _filteredChannels;
      final grid = app.settings.liveChannelGrid;
      final inlineFilters = grid && width >= 600;
      Widget filterControl(Widget child) =>
          inlineFilters ? Expanded(child: child) : child;
      final columns = grid ? liveGridColumns(width) : 1;
      final rowHeight = grid
          ? liveGridTileHeight(context)
          : 104.0 +
                (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(
                      0,
                      double.infinity,
                    ) *
                    4;
      if (!_initialFocusRequested && channels.isNotEmpty) {
        _initialFocusRequested = true;
        final requestedIndex = channels.indexWhere(
          (item) => item.id == widget.initialChannelId,
        );
        final index = requestedIndex < 0 ? 0 : requestedIndex;
        _entryFocusId = channels[index].id;
        _channelScroll = ScrollController(
          initialScrollOffset:
              (index ~/ columns) * (rowHeight + (grid ? 8 : 0)),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _firstChannelFocus.requestFocus();
        });
      }
      final selected = _channelsById[_selectedId] ?? channels.firstOrNull;
      _playerMounted =
          !grid &&
          _watching &&
          selected?.mediaUrl?.isNotEmpty == true &&
          widget.nativeReady;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 4,
            child: Column(
              children: [
                Flex(
                  direction: inlineFilters ? Axis.horizontal : Axis.vertical,
                  crossAxisAlignment: inlineFilters
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.stretch,
                  children: [
                    filterControl(
                      NovaSearchField(
                        television: true,
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) {
                          if (channels.isNotEmpty)
                            _firstChannelFocus.requestFocus();
                        },
                        decoration: const InputDecoration(
                          labelText: 'Rechercher une chaîne',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10, height: 10),
                    filterControl(
                      DropdownButtonFormField<String>(
                        key: ValueKey('tv-live-group-${_category ?? 'all'}'),
                        initialValue: _category,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Catégorie',
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: null,
                            child: Text('Toutes les chaînes'),
                          ),
                          for (final group in _categories)
                            DropdownMenuItem(
                              value: group,
                              child: Text(
                                group,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) => setState(() => _category = value),
                      ),
                    ),
                    const SizedBox(width: 10, height: 10),
                    filterControl(
                      DropdownButtonFormField<CatalogOrder>(
                        key: ValueKey(
                          'tv-live-order-${app.catalogPreferences.ruleFor(MediaKind.live).order.name}',
                        ),
                        initialValue: app.catalogPreferences
                            .ruleFor(MediaKind.live)
                            .order,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Ordre des chaînes',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: CatalogOrder.source,
                            child: Text('Ordre de la source'),
                          ),
                          DropdownMenuItem(
                            value: CatalogOrder.titleAsc,
                            child: Text('Titre · A → Z'),
                          ),
                          DropdownMenuItem(
                            value: CatalogOrder.titleDesc,
                            child: Text('Titre · Z → A'),
                          ),
                          DropdownMenuItem(
                            value: CatalogOrder.category,
                            child: Text('Mes catégories'),
                          ),
                          DropdownMenuItem(
                            value: CatalogOrder.yearDesc,
                            child: Text('Année'),
                          ),
                        ],
                        onChanged: (order) {
                          if (order != null) {
                            app.updateCatalogPreferences(
                              app.catalogPreferences.copyWithRule(
                                MediaKind.live,
                                app.catalogPreferences
                                    .ruleFor(MediaKind.live)
                                    .copyWith(order: order),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      Widget tile(BuildContext context, int index) {
                        final item = channels[index];
                        return Padding(
                          padding: grid
                              ? EdgeInsets.zero
                              : const EdgeInsets.only(bottom: 6),
                          child: TvTile(
                            key: ValueKey('tv-channel-${item.id}'),
                            focusNode: item.id == _entryFocusId
                                ? _firstChannelFocus
                                : null,
                            selected: selected?.id == item.id,
                            label: item.title,
                            onPressed: () {
                              if (grid) {
                                unawaited(_openGridChannel(item, channels));
                              } else if (_watching &&
                                  selected?.id == item.id &&
                                  _selectedId == item.id) {
                                _fullscreen.value++;
                              } else {
                                _selectChannel(item);
                              }
                            },
                            child: grid
                                ? LiveChannelArtwork(
                                    controller: app,
                                    channel: item,
                                  )
                                : Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 13,
                                    ),
                                    child: Row(
                                      children: [
                                        ChannelLogo(
                                          title: item.title,
                                          url: app.posterFor(item),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.title,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              ChannelProgramme(
                                                controller: app,
                                                channel: item,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                        );
                      }

                      return grid
                          ? GridView.builder(
                              key: const ValueKey('tv-live-channel-grid'),
                              controller: _channelScroll,
                              gridDelegate: liveGridDelegate(
                                columns,
                                rowHeight,
                              ),
                              itemCount: channels.length,
                              itemBuilder: tile,
                            )
                          : ListView.builder(
                              controller: _channelScroll,
                              itemExtent: rowHeight,
                              itemCount: channels.length,
                              itemBuilder: tile,
                            );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (!grid) ...[
            const SizedBox(width: 20),
            Expanded(
              flex: 7,
              child: selected == null
                  ? const Center(
                      child: Text('Ajoutez une source ou changez vos filtres.'),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _playerMounted
                              ? _player(selected, channels)
                              : const Center(
                                  child: Icon(
                                    Icons.live_tv,
                                    size: 64,
                                    color: novaMuted,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          selected.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            FilledButton.icon(
                              onPressed: () {
                                if (!_watching)
                                  setState(() => _watching = true);
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted) _fullscreen.value++;
                                });
                                WidgetsBinding.instance.scheduleFrame();
                              },
                              icon: const Icon(Icons.fullscreen),
                              label: const Text('Regarder'),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Favori',
                              onPressed: () => app.toggleFavorite(selected.id),
                              icon: Icon(
                                app.favorites.contains(selected.id)
                                    ? Icons.favorite
                                    : Icons.favorite_border,
                                color: app.favorites.contains(selected.id)
                                    ? novaHighlight
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (context) {
                            final now = DateTime.now();
                            final current = app
                                .guideFor(selected)
                                .where(
                                  (p) =>
                                      !p.start.isAfter(now) &&
                                      p.end.isAfter(now),
                                )
                                .firstOrNull;
                            return Text(
                              current == null
                                  ? 'OK : choisir la chaîne · OK à nouveau : plein écran'
                                  : '${current.title}\n${current.description}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: novaMuted),
                            );
                          },
                        ),
                      ],
                    ),
            ),
          ],
        ],
      );
    },
  );
}
