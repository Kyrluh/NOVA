import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/models.dart';
import '../../domain/episode_resume.dart';
import '../../state/app_controller.dart';
import '../pages/playback_page.dart';
import '../widgets/media_artwork.dart';
import '../widgets/platform_logo.dart';
import '../theme.dart';
import 'tv_widgets.dart';
import '../widgets/variant_picker.dart';

class TvDetails extends StatefulWidget {
  const TvDetails({super.key, required this.controller, required this.item});
  final AppController controller;
  final MediaItem item;
  @override
  State<TvDetails> createState() => _TvDetailsState();
}

class _TvDetailsState extends State<TvDetails> {
  late MediaItem _item = widget.controller.preferredVariant(widget.item);
  int _season = 0;
  final _episodesScroll = ScrollController(keepScrollOffset: false);
  final _resumeFocus = FocusNode(debugLabel: 'TV current resume episode');
  String? _lastResumeId;
  bool _revealRequested = false;
  bool _playing = false;
  bool _focusAfterReturn = false;

  EpisodeResumeTarget? _syncResume(double extent) {
    final target = episodeResumeTarget(_item, widget.controller.progress);
    final token = target == null
        ? null
        : '${target.episode.id}|${target.seasonIndex}|${target.episodeIndex}';
    if (target == null) _focusAfterReturn = false;
    if (_lastResumeId != token) {
      _lastResumeId = token;
      _revealRequested = target != null;
      if (target != null) _season = target.seasonIndex;
    }
    if (_revealRequested &&
        target?.seasonIndex == _season &&
        !_playing &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _revealRequested = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _lastResumeId != token ||
            !_episodesScroll.hasClients ||
            _playing) {
          return;
        }
        _episodesScroll.jumpTo(
          (target!.episodeIndex * extent).clamp(
            0.0,
            _episodesScroll.position.maxScrollExtent,
          ),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _lastResumeId == token &&
              _focusAfterReturn &&
              !_playing) {
            _focusAfterReturn = false;
            _resumeFocus.requestFocus();
          }
        });
        if (_focusAfterReturn) WidgetsBinding.instance.scheduleFrame();
      });
    }
    return target;
  }

  @override
  void dispose() {
    widget.controller.cancelDetails(_item);
    _episodesScroll.dispose();
    _resumeFocus.dispose();
    super.dispose();
  }

  bool _loading = false;
  String _movieSynopsis = '';
  String? _error;
  int _request = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _request == 0) _load();
    });
  }

  Future<void> _load() async {
    final request = ++_request;
    if (_item.detailsLoaded || _item.isDemo) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      bool show(MediaItem detailed) {
        if (!mounted || request != _request || identical(_item, detailed)) {
          return false;
        }
        setState(() {
          _item = detailed;
          _loading = false;
          _lastResumeId = null;
        });
        return true;
      }

      final detailed = await widget.controller.loadDetails(
        _item,
        onAvailable: (detail) async {
          if (show(detail)) await WidgetsBinding.instance.endOfFrame;
        },
      );
      show(detailed);
    } catch (_) {
      if (mounted && request == _request && _loading) {
        setState(
          () => _error = 'Informations indisponibles. Vous pouvez réessayer.',
        );
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _play(String uri, String title, String id) async {
    setState(() => _playing = true);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NovaPlaybackPage(
          controller: widget.controller,
          uri: uri,
          title: title,
          live: false,
          mediaId: id,
          seriesId: _item.kind == MediaKind.series ? _item.id : null,
          television: true,
        ),
      ),
    );
    if (mounted) {
      unawaited(widget.controller.syncDriveResume(force: true));
      setState(() {
        _playing = false;
        _lastResumeId = null;
        _focusAfterReturn = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final app = widget.controller;
      final hasEpisodeDescriptions = _item.seasons.any(
        (season) => season.episodes.any(
          (episode) => episode.description.trim().isNotEmpty,
        ),
      );
      final extent =
          (hasEpisodeDescriptions ? 156.0 : 96.0) *
          (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 3.0);
      final resume = _syncResume(extent);
      final episodes = _item.seasons.isEmpty
          ? const <DemoEpisode>[]
          : _item.seasons[_season].episodes;
      return TvPageFrame(
        title: _item.title,
        autofocusBack: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 170,
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: double.infinity,
                    width: double.infinity,
                    child: MediaArtwork(item: _item, controller: app),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      flex: 0,
                      fit: FlexFit.loose,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              _item.kind == MediaKind.series &&
                                  _item.seasons.isNotEmpty
                              ? bounds.maxHeight * .40
                              : bounds.maxHeight * .60,
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              VariantPicker(
                                controller: app,
                                item: _item,
                                onChanged: (version) {
                                  widget.controller.cancelDetails(_item);
                                  _request++;
                                  setState(() {
                                    if (_item.kind == MediaKind.movie &&
                                        _movieSynopsis.isEmpty) {
                                      _movieSynopsis = app
                                          .descriptionFor(_item)
                                          .trim();
                                    }
                                    _item = version;
                                    _season = 0;
                                    _error = null;
                                    _loading = false;
                                    _lastResumeId = null;
                                  });
                                  if (_movieSynopsis.isEmpty ||
                                      version.mediaUrl?.isNotEmpty != true) {
                                    _load();
                                  }
                                },
                              ),
                              PlatformCategoryLine(
                                platforms: app.platformPreferences.platformsFor(
                                  _item,
                                ),
                                label: [
                                  if (_item.year > 0) '${_item.year}',
                                  _item.category,
                                  if (_item.durationMinutes > 0)
                                    '${_item.durationMinutes} min',
                                ].join(' · '),
                                style: const TextStyle(color: novaMuted),
                                details: true,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 10,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (_item.kind == MediaKind.movie &&
                                      _item.mediaUrl?.isNotEmpty == true)
                                    FilledButton.icon(
                                      key: const ValueKey('tv-details-primary'),
                                      autofocus: true,
                                      onPressed: () => _play(
                                        _item.mediaUrl!,
                                        _item.title,
                                        _item.id,
                                      ),
                                      icon: const Icon(Icons.play_arrow),
                                      label: Text(
                                        app.canResume(_item)
                                            ? 'Reprendre le film'
                                            : 'Lire le film',
                                      ),
                                    ),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        app.toggleFavorite(_item.id),
                                    icon: Icon(
                                      app.favorites.contains(_item.id)
                                          ? Icons.favorite
                                          : Icons.favorite_border,
                                      color: app.favorites.contains(_item.id)
                                          ? novaHighlight
                                          : null,
                                    ),
                                    label: Text(
                                      app.favorites.contains(_item.id)
                                          ? 'Dans les favoris'
                                          : 'Ajouter aux favoris',
                                    ),
                                  ),
                                  if (_item.kind != MediaKind.live)
                                    OutlinedButton.icon(
                                      key: const ValueKey(
                                        'tv-details-watchlist',
                                      ),
                                      onPressed: () =>
                                          app.toggleWatchlist(_item),
                                      icon: Icon(
                                        app.isWatchlisted(_item)
                                            ? Icons.bookmark
                                            : Icons.bookmark_border,
                                      ),
                                      label: Text(
                                        app.isWatchlisted(_item)
                                            ? 'Retirer de Ma liste'
                                            : 'Ajouter à Ma liste',
                                      ),
                                    ),
                                  if (app.canResume(_item))
                                    TextButton(
                                      onPressed: () =>
                                          app.dismissResume(_item.id),
                                      child: const Text('Retirer de Reprendre'),
                                    ),
                                ],
                              ),
                              if (_loading &&
                                  app.needsDetailLoadingIndicator(_item))
                                const LinearProgressIndicator(),
                              if (_error != null)
                                Row(
                                  children: [
                                    Expanded(child: Text(_error!)),
                                    TextButton(
                                      onPressed: _load,
                                      child: const Text('Réessayer'),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_item.kind != MediaKind.series ||
                        _item.seasons.isEmpty) ...[
                      const SizedBox(height: 8),
                      if (_item.kind == MediaKind.movie)
                        Expanded(child: _synopsis(bounds.maxHeight))
                      else
                        _synopsis(bounds.maxHeight),
                    ],
                    if (_item.kind == MediaKind.series &&
                        _item.seasons.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 180,
                            child: DropdownButtonFormField<int>(
                              key: ValueKey('tv-season-${_item.id}-$_season'),
                              initialValue: _season,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Saison',
                              ),
                              items: [
                                for (var i = 0; i < _item.seasons.length; i++)
                                  DropdownMenuItem(
                                    value: i,
                                    child: Text(
                                      'Saison ${_item.seasons[i].number}',
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() {
                                    _season = value;
                                    _revealRequested =
                                        resume?.seasonIndex == value;
                                  });
                                }
                              },
                            ),
                          ),
                          if (resume?.episode.mediaUrl?.isNotEmpty == true)
                            FilledButton.icon(
                              key: const ValueKey('tv-details-primary'),
                              autofocus: true,
                              onPressed: () => _play(
                                resume!.episode.mediaUrl!,
                                resume.episode.title,
                                resume.episode.id,
                              ),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Reprendre l’épisode'),
                            )
                          else if (episodes.any(
                            (e) => e.mediaUrl?.isNotEmpty == true,
                          ))
                            FilledButton.icon(
                              key: const ValueKey('tv-details-primary'),
                              autofocus: true,
                              onPressed: () {
                                final first = episodes.firstWhere(
                                  (e) => e.mediaUrl?.isNotEmpty == true,
                                );
                                _play(first.mediaUrl!, first.title, first.id);
                              },
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Lire l’épisode'),
                            ),
                          if (resume != null)
                            Text(
                              'S${_item.seasons[resume.seasonIndex].number.toString().padLeft(2, '0')} · E${resume.episode.number.toString().padLeft(2, '0')}',
                              style: const TextStyle(color: novaMuted),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _synopsis(bounds.maxHeight),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView.builder(
                          key: ValueKey('tv-episodes-${_item.id}-$_season'),
                          controller: _episodesScroll,
                          itemExtent: extent,
                          itemCount: episodes.length,
                          itemBuilder: (context, index) {
                            final episode = episodes[index];
                            final progress = app.progress[episode.id];
                            final highlighted =
                                !_playing &&
                                resume?.seasonIndex == _season &&
                                resume?.episodeIndex == index;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _TvEpisodeFocus(
                                key: ValueKey(episode.id),
                                resumeFocus: highlighted ? _resumeFocus : null,
                                watched: progress?.completed == true,
                                onToggle: () =>
                                    app.toggleEpisodeWatched(episode.id),
                                builder: (context, rowFocus, watchButton) => TvTile(
                                  key: ValueKey('tv-episode-${episode.id}'),
                                  selected: highlighted,
                                  highlightSelection: false,
                                  focusNode: rowFocus,
                                  label:
                                      'Épisode ${episode.number} : ${episode.title}',
                                  onPressed: () {
                                    if (episode.mediaUrl?.isNotEmpty == true) {
                                      _play(
                                        episode.mediaUrl!,
                                        episode.title,
                                        episode.id,
                                      );
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              '${episode.number}'.padLeft(
                                                2,
                                                '0',
                                              ),
                                              style: const TextStyle(
                                                fontSize: 20,
                                              ),
                                            ),
                                            const SizedBox(width: 16),
                                            Expanded(
                                              child: Text(
                                                episode.title,
                                                maxLines: highlighted ? 1 : 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            watchButton,
                                          ],
                                        ),
                                        if (highlighted)
                                          const Text(
                                            'À reprendre',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        if (episode.description
                                            .trim()
                                            .isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: Text(
                                              episode.description.trim(),
                                              style: const TextStyle(
                                                color: novaMuted,
                                                fontSize: 13,
                                              ),
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        if (progress != null &&
                                            progress.fraction > 0)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 8,
                                            ),
                                            child: LinearProgressIndicator(
                                              value: progress.fraction,
                                              minHeight: 3,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ] else if (_item.kind == MediaKind.series &&
                        !_loading &&
                        _error == null)
                      const Text('Aucun épisode disponible dans cette source.'),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _synopsis(double availableHeight) => _TvSynopsis(
    key: ValueKey(
      'tv-synopsis-${_item.kind == MediaKind.movie ? widget.item.id : _item.id}',
    ),
    description: _movieSynopsis.isNotEmpty
        ? _movieSynopsis
        : widget.controller.descriptionFor(_item),
    expandedHeight: (availableHeight * .24).clamp(72.0, 180.0).toDouble(),
    full: _item.kind == MediaKind.movie,
  );
}

class _TvEpisodeFocus extends StatefulWidget {
  const _TvEpisodeFocus({
    super.key,
    required this.resumeFocus,
    required this.watched,
    required this.onToggle,
    required this.builder,
  });

  final FocusNode? resumeFocus;
  final bool watched;
  final VoidCallback onToggle;
  final Widget Function(BuildContext, FocusNode, Widget) builder;

  @override
  State<_TvEpisodeFocus> createState() => _TvEpisodeFocusState();
}

class _TvEpisodeFocusState extends State<_TvEpisodeFocus> {
  final _row = FocusNode();
  final _watch = FocusNode(skipTraversal: true);

  @override
  void dispose() {
    _row.dispose();
    _watch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.resumeFocus ?? _row;
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (row.hasPrimaryFocus && key == LogicalKeyboardKey.arrowRight) {
          _watch.requestFocus();
          return KeyEventResult.handled;
        }
        if (_watch.hasPrimaryFocus) {
          if (key == LogicalKeyboardKey.arrowLeft) {
            row.requestFocus();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowUp) {
            final direction = key == LogicalKeyboardKey.arrowDown
                ? TraversalDirection.down
                : TraversalDirection.up;
            if (!row.focusInDirection(direction)) row.requestFocus();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: widget.builder(
        context,
        row,
        IconButton(
          focusNode: _watch,
          tooltip: widget.watched ? 'Marquer comme non vu' : 'Marquer comme vu',
          onPressed: widget.onToggle,
          style: ButtonStyle(
            foregroundColor: const WidgetStatePropertyAll(novaHighlight),
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? const BorderSide(color: novaHighlight, width: 2)
                  : BorderSide.none,
            ),
          ),
          icon: Icon(
            widget.watched ? Icons.check_circle : Icons.radio_button_unchecked,
          ),
        ),
      ),
    );
  }
}

class _TvSynopsis extends StatefulWidget {
  const _TvSynopsis({
    super.key,
    required this.description,
    required this.expandedHeight,
    required this.full,
  });
  final String description;
  final double expandedHeight;
  final bool full;
  @override
  State<_TvSynopsis> createState() => _TvSynopsisState();
}

class _TvSynopsisState extends State<_TvSynopsis> {
  final _scroll = ScrollController();
  bool _expanded = false;
  bool _focused = false;
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _scrollWithRemote(FocusNode _, KeyEvent event) {
    if ((!_expanded && !widget.full) ||
        !_scroll.hasClients ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final next =
        (_scroll.offset + (key == LogicalKeyboardKey.arrowDown ? 54 : -54))
            .clamp(0.0, _scroll.position.maxScrollExtent);
    if (next == _scroll.offset) return KeyEventResult.ignored;
    _scroll.jumpTo(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final text = widget.description.isEmpty
          ? 'Aucun synopsis fourni par cette source.'
          : widget.description;
      if (widget.full) {
        return Focus(
          onKeyEvent: _scrollWithRemote,
          onFocusChange: (value) => setState(() => _focused = value),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _focused ? novaHighlight : Colors.white12,
              ),
            ),
            child: Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                key: const ValueKey('tv-movie-synopsis'),
                controller: _scroll,
                child: Text(text),
              ),
            ),
          ),
        );
      }
      final previewLines = widget.expandedHeight >= 120 ? 4 : 3;
      final painter = TextPainter(
        text: TextSpan(text: text, style: DefaultTextStyle.of(context).style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: previewLines,
      )..layout(maxWidth: bounds.maxWidth);
      final canExpand = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_expanded)
            Focus(
              onFocusChange: (value) => setState(() => _focused = value),
              onKeyEvent: _scrollWithRemote,
              child: Container(
                height: widget.expandedHeight,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _focused ? novaHighlight : Colors.white12,
                    width: 2,
                  ),
                ),
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    key: const ValueKey('tv-synopsis-expanded'),
                    controller: _scroll,
                    child: Text(text),
                  ),
                ),
              ),
            )
          else
            Text(text, maxLines: previewLines, overflow: TextOverflow.ellipsis),
          if (canExpand)
            TextButton.icon(
              key: const ValueKey('tv-synopsis-toggle'),
              style: TextButton.styleFrom(foregroundColor: novaHighlight),
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              label: Text(_expanded ? 'Voir moins' : 'Lire la suite'),
            ),
        ],
      );
    },
  );
}
