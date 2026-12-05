import 'models.dart';
import 'user_profile.dart';

const catalogGenrePrefix = 'Genre · ';

final _genrePatterns = {
  for (final entry in preferredGenres.entries)
    entry.key: RegExp(
      r'\b(?:' +
          (entry.key == 'Animation'
                  ? ['anime', 'animation', 'animated', 'kids', 'dessin']
                  : entry.value)
              .map(RegExp.escape)
              .join('|') +
          r')s?\b',
    ),
};

/// Source categories stay selectable alongside genres explicitly identified by
/// the provider or by a known label in its category names.
class CatalogGenreIndex {
  final _matches = <String, List<String>>{};
  final _metadata = <String, List<String>>{};

  Iterable<String> groupsFor(MediaItem item) sync* {
    yield item.category;
    if (item.kind == MediaKind.live) return;
    yield* _genres(item.category);
    if (item.genre.isNotEmpty) {
      yield* _metadata.putIfAbsent(
        item.genre,
        () => [
          for (final label in item.genre.split(RegExp(r'[,;|/]')))
            if (label.trim().isNotEmpty) ..._providedGenre(label.trim()),
        ],
      );
    }
  }

  List<String> _providedGenre(String label) {
    final known = _genres(label);
    return known.isEmpty ? ['$catalogGenrePrefix$label'] : known;
  }

  List<String> _genres(String text) => _matches.putIfAbsent(text, () {
    final normalized = genreText(text);
    return [
      for (final entry in _genrePatterns.entries)
        if (entry.value.hasMatch(normalized)) '$catalogGenrePrefix${entry.key}',
    ];
  });
}
