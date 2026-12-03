import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../domain/episode_resume.dart';
import '../../domain/source_models.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import '../adaptive.dart';
import '../widgets/media_artwork.dart';
import '../widgets/page_widgets.dart';
import '../widgets/platform_logo.dart';
import '../widgets/variant_picker.dart';
import '../widgets/windows_motion.dart';

void showMediaDetails(
  BuildContext context, {
  required AppController controller,
  required MediaItem item,
  required void Function(String uri, String title, String id) onPlay,
  bool? mobileUI,
}) {
  final android = mobileUI ?? NovaAdaptiveScope.isAndroid(context);
  final origin = WindowsPosterOrigin.current;
  if (!android &&
      windowsMotionEnabled(context, controller.settings.animations)) {
    final artwork = GlobalKey();
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black87,
      transitionDuration: const Duration(milliseconds: 275),
      pageBuilder: (context, _, _) => NovaAdaptiveScope(
        android: false,
        child: _DetailsDialog(
          controller: controller,
          item: item,
          onPlay: onPlay,
          artworkKey: artwork,
        ),
      ),
      transitionBuilder: (context, animation, _, child) {
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final progress = Curves.easeInOutCubic.transform(animation.value);
            final target = artwork.currentContext?.findRenderObject();
            final overlay = Overlay.of(context).context.findRenderObject();
            final flight =
                origin != null &&
                progress > 0 &&
                progress < 1 &&
                target is RenderBox &&
                target.attached &&
                target.hasSize &&
                overlay is RenderBox;
            return Stack(
              fit: StackFit.expand,
              children: [
                Opacity(
                  opacity: progress,
                  child: Transform.scale(
                    scale: origin == null ? .97 + progress * .03 : 1,
                    child: child,
                  ),
                ),
                if (flight)
                  Positioned.fromRect(
                    key: const ValueKey('windows-artwork-flight'),
                    rect: Rect.lerp(
                      overlay.globalToLocal(origin.topLeft) & origin.size,
                      target.localToGlobal(Offset.zero, ancestor: overlay) &
                          target.size,
                      progress,
                    )!,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: (1 - progress).clamp(0, .35) / .35,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: MediaArtwork(
                            item: item,
                            controller: controller,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
    return;
  }
  showDialog<void>(
    context: context,
    builder: (context) => NovaAdaptiveScope(
      android: android,
      child: _DetailsDialog(controller: controller, item: item, onPlay: onPlay),
    ),
  );
}

class _DetailsDialog extends StatefulWidget {
  const _DetailsDialog({
    required this.controller,
    required this.item,
    required this.onPlay,
    this.artworkKey,
  });
  final AppController controller;
  final MediaItem item;
  final void Function(String uri, String title, String id) onPlay;
  final GlobalKey? artworkKey;
  @override
  State<_DetailsDialog> createState() => _DetailsDialogState();
}

class _DetailsDialogState extends State<_DetailsDialog> {
  late MediaItem _item;
  int _season = 0;
  bool _loading = false;
  String _movieSynopsis = '';
  String? _error;
  int _request = 0;
  final _resumeKey = GlobalKey(debugLabel: 'current-resume-episode');
  String? _lastResumeId;
  bool _revealRequested = false;
  bool _expandedSynopsis = false;

  EpisodeResumeTarget? _syncResume() {
    final target = episodeResumeTarget(_item, widget.controller.progress);
    if (_lastResumeId != target?.episode.id) {
      _lastResumeId = target?.episode.id;
      _revealRequested = target != null;
      if (target != null) _season = target.seasonIndex;
    }
    if (_revealRequested && target?.seasonIndex == _season) {
      _revealRequested = false;
      final expected = target!.episode.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _lastResumeId != expected) return;
        final targetContext = _resumeKey.currentContext;
        if (targetContext != null) {
          Scrollable.ensureVisible(
            targetContext,
            alignment: .35,
            duration: const Duration(milliseconds: 160),
          );
        }
      });
    }
    return target;
  }

  @override
  void initState() {
    super.initState();
    _item = widget.controller.preferredVariant(widget.item);
    _load();
  }

  @override
  void dispose() {
    _request++;
    widget.controller.cancelDetails(_item);
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    if (_item.isDemo || _item.detailsLoaded) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detailed = await widget.controller.loadDetails(_item);
      if (mounted && request == _request) {
        setState(() {
          _item = detailed;
          _season = 0;
          _lastResumeId = null;
        });
      }
    } catch (error) {
      if (mounted && request == _request) {
        setState(
          () => _error = error is SourceException ? error.message : 'Impossible de charger les informations. Réessayez dans un instant.',
        );
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _play(String uri, String title, String id) {
    Navigator.pop(context);
    widget.onPlay(uri, title, id);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final app = widget.controller;
      final item = _item;
      final resume = _syncResume();
      final tablet = novaTablet(context);
      final android = NovaAdaptiveScope.isAndroid(context);
      final compact = android && MediaQuery.sizeOf(context).width < 600;
      final metadata = [
        if (item.year > 0) '${item.year}',
        item.category,
        if (item.durationMinutes > 0) '${item.durationMinutes} min',
        if (item.seasons.isNotEmpty) '${item.seasons.length} saisons',
      ].join('   •   ');
      return Dialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tablet
              ? 12
              : compact
              ? 8
              : 40,
          vertical: compact ? 12 : 24,
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: tablet
              ? (MediaQuery.sizeOf(context).width - 24).clamp(0, 1000)
              : compact
              ? MediaQuery.sizeOf(context).width - 16
              : (MediaQuery.sizeOf(context).width - 80).clamp(0, 1100),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight:
                  (MediaQuery.sizeOf(context).height -
                          MediaQuery.viewInsetsOf(context).bottom -
                          (compact ? 32 : 70))
                      .clamp(0, double.infinity),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: tablet
                        ? 168
                        : compact
                        ? 160
                        : 235,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (tablet)
                          Row(
                            children: [
                              SizedBox(
                                width: 112,
                                child: MediaArtwork(
                                  item: item,
                                  controller: app,
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    20,
                                    52,
                                    20,
                                  ),
                                  child: Text(
                                    item.title,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          MediaArtwork(
                            key: widget.artworkKey,
                            item: item,
                            landscape: true,
                            controller: app,
                          ),
                        if (!tablet)
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, novaSurface],
                              ),
                            ),
                          ),
                        Positioned(
                          top: 12,
                          right: 12,
                          child: IconButton.filledTonal(
                            tooltip: 'Fermer',
                            onPressed: () => Navigator.pop(context),
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ),
                        if (!tablet)
                          Positioned(
                            left: 28,
                            right: 28,
                            bottom: 16,
                            child: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: MediaQuery.sizeOf(context).width < 600
                                    ? 28
                                    : 34,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_loading && app.needsDetailLoadingIndicator(_item))
                    const LinearProgressIndicator(minHeight: 2),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      compact
                          ? 16
                          : tablet
                          ? 18
                          : 28,
                      10,
                      compact
                          ? 16
                          : tablet
                          ? 18
                          : 28,
                      20,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        VariantPicker(
                          controller: app,
                          item: item,
                          onChanged: (version) {
                            final keepSynopsis = _item.kind == MediaKind.movie;
                            widget.controller.cancelDetails(_item);
                            _request++;
                            setState(() {
                              if (keepSynopsis && _movieSynopsis.isEmpty) {
                                _movieSynopsis = app
                                    .descriptionFor(_item)
                                    .trim();
                              }
                              _item = version;
                              _season = 0;
                              _lastResumeId = null;
                              _error = null;
                              _loading = false;
                              if (!keepSynopsis) _expandedSynopsis = false;
                            });
                            if (_movieSynopsis.isEmpty ||
                                version.mediaUrl?.isNotEmpty != true) {
                              _load();
                            }
                          },
                        ),
                        PlatformCategoryLine(
                          platforms: app.platformPreferences.platformsFor(item),
                          label: metadata,
                          style: const TextStyle(color: novaMuted),
                          details: true,
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            if (item.kind != MediaKind.series &&
                                item.mediaUrl?.isNotEmpty == true)
                              FilledButton.icon(
                                key: const ValueKey('details-primary'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                onPressed: () =>
                                    _play(item.mediaUrl!, item.title, item.id),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(
                                  (app.progress[item.id]?.positionSeconds ??
                                                  0) >
                                              0 &&
                                          app.progress[item.id]?.completed !=
                                              true
                                      ? 'Reprendre'
                                      : 'Lecture',
                                ),
                              ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                              onPressed: () => app.toggleFavorite(item.id),
                              icon: Icon(
                                app.favorites.contains(item.id)
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: app.favorites.contains(item.id)
                                    ? novaHighlight
                                    : null,
                              ),
                              label: Text(
                                app.favorites.contains(item.id)
                                    ? 'Dans mes favoris'
                                    : 'Ajouter aux favoris',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => app.toggleWatchlist(item),
                              icon: Icon(
                                app.isWatchlisted(item)
                                    ? Icons.bookmark
                                    : Icons.bookmark_border,
                              ),
                              label: Text(
                                app.isWatchlisted(item)
                                    ? 'Retirer de Ma liste'
                                    : 'Ajouter à Ma liste',
                              ),
                            ),
                            if (_error != null)
                              TextButton.icon(
                                onPressed: _loading ? null : _load,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Réessayer'),
                              ),
                          ],
                        ),
                        if (item.seasons.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          _seasonActions(item, resume),
                        ],
                        const SizedBox(height: 16),
                        _synopsis(tablet),
                        if (_error != null) ...[
                          const SizedBox(height: 16),
                          NovaNotice(icon: Icons.info_outline, text: _error!),
                        ],
                        if (item.isDemo) ...[
                          const SizedBox(height: 20),
                          const NovaNotice(
                            icon: Icons.auto_awesome_outlined,
                            text: 'Création fictive du catalogue de démonstration. Aucun flux vidéo n’est associé à cette fiche.',
                          ),
                        ],
                        if (!_loading &&
                            !item.isDemo &&
                            item.kind == MediaKind.series &&
                            item.seasons.isEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 20),
                            child: Text(
                              'Aucun épisode fourni par cette source.',
                              style: TextStyle(color: novaMuted),
                            ),
                          ),
                        if (item.seasons.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          for (final entry
                              in item.seasons[_season].episodes.indexed)
                            _episode(
                              app,
                              entry.$2,
                              item.isDemo,
                              resume?.seasonIndex == _season &&
                                  resume?.episodeIndex == entry.$1,
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _seasonActions(MediaItem item, EpisodeResumeTarget? resume) {
    final episodes =
        item.seasons[_season.clamp(0, item.seasons.length - 1)].episodes;
    final firstPlayable = episodes
        .where((episode) => episode.mediaUrl?.isNotEmpty == true)
        .firstOrNull;
    return Wrap(
      key: const ValueKey('details-season-actions'),
      spacing: 14,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DropdownButton<int>(
          value: _season.clamp(0, item.seasons.length - 1),
          itemHeight: 48,
          items: [
            for (var i = 0; i < item.seasons.length; i++)
              DropdownMenuItem(
                value: i,
                child: Text('Saison ${item.seasons[i].number}'),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() {
                _season = value;
                _revealRequested = resume?.seasonIndex == value;
              });
            }
          },
        ),
        if (resume?.episode.mediaUrl?.isNotEmpty == true)
          FilledButton.icon(
            key: const ValueKey('details-primary'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: () => _play(
              resume!.episode.mediaUrl!,
              '${item.title} · ${resume.episode.title}',
              resume.episode.id,
            ),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Reprendre l’épisode'),
          )
        else if (firstPlayable != null)
          FilledButton.icon(
            key: const ValueKey('details-primary'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: () => _play(
              firstPlayable.mediaUrl!,
              '${item.title} · ${firstPlayable.title}',
              firstPlayable.id,
            ),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Lire l’épisode'),
          ),
        if (resume != null)
          Text(
            'S${item.seasons[resume.seasonIndex].number.toString().padLeft(2, '0')} · E${resume.episode.number.toString().padLeft(2, '0')}',
            style: const TextStyle(color: novaMuted),
          ),
      ],
    );
  }

  Widget _synopsis(bool tablet) => LayoutBuilder(
    builder: (context, bounds) {
      final synopsis = _movieSynopsis.isNotEmpty
          ? _movieSynopsis
          : widget.controller.descriptionFor(_item);
      final description = synopsis.isEmpty
          ? 'Aucun synopsis fourni par cette source.'
          : synopsis;
      final style = TextStyle(
        fontSize: tablet ? 13 : 15,
        height: tablet ? 1.45 : 1.7,
      );
      if (_item.kind == MediaKind.movie) {
        return Text(
          description,
          key: const ValueKey('details-synopsis'),
          style: style,
        );
      }
      final previewLines = MediaQuery.sizeOf(context).height >= 600 ? 8 : 5;
      final painter = TextPainter(
        text: TextSpan(text: description, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: previewLines,
      )..layout(maxWidth: bounds.maxWidth);
      final canExpand = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        key: const ValueKey('details-synopsis'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            description,
            style: style,
            maxLines: _expandedSynopsis ? null : previewLines,
            overflow: _expandedSynopsis
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
          ),
          if (canExpand)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: novaHighlight),
              onPressed: () =>
                  setState(() => _expandedSynopsis = !_expandedSynopsis),
              icon: Icon(
                _expandedSynopsis ? Icons.expand_less : Icons.expand_more,
              ),
              label: Text(_expandedSynopsis ? 'Voir moins' : 'Lire la suite'),
            ),
        ],
      );
    },
  );

  Widget _episode(
    AppController app,
    DemoEpisode episode,
    bool demo,
    bool resume,
  ) {
    final progress = app.progress[episode.id];
    final watched = progress?.completed == true;
    final accent = Theme.of(context).colorScheme.primary;
    final url = episode.mediaUrl;
    final android = NovaAdaptiveScope.isAndroid(context);
    return Padding(
      key: resume ? _resumeKey : ValueKey('episode-${episode.id}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        child: Builder(
          builder: (context) {
            final focused = Focus.of(context).hasFocus;
            return Material(
              color: resume ? accent.withValues(alpha: .16) : novaSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: focused
                      ? novaHighlight
                      : resume && !android
                      ? accent
                      : Colors.white24,
                  width: focused ? 3 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                selected: resume,
                onTap: url == null || url.isEmpty
                    ? null
                    : () => _play(
                        url,
                        '${_item.title} · ${episode.title}',
                        episode.id,
                      ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                minVerticalPadding: 10,
                leading: Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .05),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text('${episode.number}'.padLeft(2, '0')),
                ),
                title: Text(
                  episode.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      [
                        if (episode.durationMinutes > 0)
                          '${episode.durationMinutes} min',
                        if (demo) 'Épisode fictif',
                        if (resume) 'À reprendre',
                        if (watched) 'Vu',
                      ].join(' • '),
                    ),
                    if (episode.description.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          episode.description.trim(),
                          style: const TextStyle(color: novaMuted),
                        ),
                      ),
                    if (progress != null && progress.fraction > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: LinearProgressIndicator(
                          value: progress.fraction,
                          minHeight: 2,
                        ),
                      ),
                  ],
                ),
                trailing: IconButton(
                  tooltip: watched
                      ? 'Marquer comme non vu'
                      : 'Marquer comme vu',
                  onPressed: () => app.toggleEpisodeWatched(episode.id),
                  color: novaHighlight,
                  icon: Icon(
                    watched ? Icons.check_circle : Icons.radio_button_unchecked,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
