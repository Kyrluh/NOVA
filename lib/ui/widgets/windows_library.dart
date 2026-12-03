import 'package:flutter/material.dart';

import '../../domain/internet_catalog.dart';
import '../../domain/models.dart';
import '../../state/app_controller.dart';
import '../theme.dart';

class WindowsLibraryActions extends InheritedWidget {
  const WindowsLibraryActions({
    super.key,
    required this.play,
    required super.child,
  });
  final ValueChanged<MediaItem> play;

  static ValueChanged<MediaItem>? playbackOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WindowsLibraryActions>()?.play;

  @override
  bool updateShouldNotify(WindowsLibraryActions oldWidget) =>
      play != oldWidget.play;
}

Future<MediaItem?> showWindowsQuickSearch(
  BuildContext context,
  AppController app,
) {
  final index = [
    for (final item in app.items)
      (item: item, title: internetTitleKey(item.title)),
  ];
  var results = <MediaItem>[];
  return showDialog<MediaItem>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => Dialog(
        child: SizedBox(
          width: 580,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Recherche rapide',
                    hintText: 'Film, série ou chaîne',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) {
                    final query = internetTitleKey(value);
                    update(() {
                      results = query.isEmpty
                          ? []
                          : index
                                .where((entry) => entry.title.contains(query))
                                .take(7)
                                .map((entry) => entry.item)
                                .toList();
                    });
                  },
                  onSubmitted: (_) {
                    if (results.isNotEmpty)
                      Navigator.pop(context, results.first);
                  },
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: results.length,
                    itemBuilder: (context, i) {
                      final item = results[i];
                      return ListTile(
                        leading: Icon(switch (item.kind) {
                          MediaKind.live => Icons.live_tv_outlined,
                          MediaKind.series => Icons.video_library_outlined,
                          MediaKind.movie => Icons.movie_outlined,
                        }, color: Theme.of(context).colorScheme.primary),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item.category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(context, item),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class WindowsPosterPreview extends StatelessWidget {
  const WindowsPosterPreview({
    super.key,
    required this.app,
    required this.item,
    required this.open,
    required this.play,
  });
  final AppController app;
  final MediaItem item;
  final VoidCallback open;
  final VoidCallback play;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) {
      final saved = app.isWatchlisted(item);
      final description = app.descriptionFor(item);
      return Material(
        color: novaSurface,
        elevation: 18,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: .5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                ),
                onPressed: open,
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                [
                  if (item.year > 0) item.year.toString(),
                  if (item.durationMinutes > 0) '${item.durationMinutes} min',
                  item.category,
                ].where((part) => part.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: novaMuted, fontSize: 12),
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(description, maxLines: 5, overflow: TextOverflow.ellipsis),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: play,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Lire'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => app.toggleWatchlist(item),
                    icon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline),
                    label: Text(saved ? 'Dans Ma liste' : 'Ma liste'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
