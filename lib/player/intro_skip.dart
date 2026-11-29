class PlaybackChapter {
  const PlaybackChapter(this.title, this.start, [this.end]);

  final String title;
  final Duration start;
  final Duration? end;
}

final _introTitle = RegExp(
  r"^(?:intro(?:duction)?|op|opening(?: credits| sequence| theme)?|オープニング|(?:générique|generique)(?: (?:d['’]ouverture|d['’]introduction|de début|de debut))?)(?: \d+)?$",
  caseSensitive: false,
);

PlaybackChapter? findIntroChapter(
  Iterable<PlaybackChapter> chapters,
  Duration duration,
) {
  final ordered =
      chapters.where((chapter) => !chapter.start.isNegative).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  for (var index = 0; index < ordered.length; index++) {
    final chapter = ordered[index];
    if (chapter.start > const Duration(minutes: 5)) break;
    final title = chapter.title.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!_introTitle.hasMatch(title)) continue;
    final end =
        chapter.end ??
        (index + 1 < ordered.length ? ordered[index + 1].start : null);
    if (end != null &&
        end < duration &&
        end - chapter.start >= const Duration(seconds: 3) &&
        end - chapter.start <= const Duration(minutes: 4)) {
      return PlaybackChapter(chapter.title, chapter.start, end);
    }
  }
  return null;
}
