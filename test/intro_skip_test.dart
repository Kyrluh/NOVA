import 'package:flutter_test/flutter_test.dart';
import 'package:nova_iptv/player/intro_skip.dart';

void main() {
  const length = Duration(minutes: 24);

  test('uses the next chapter boundary after an explicitly named opening', () {
    final intro = findIntroChapter(const [
      PlaybackChapter('Épisode', Duration(seconds: 100)),
      PlaybackChapter('Générique d’ouverture', Duration(seconds: 40)),
    ], length);
    expect(intro?.start, const Duration(seconds: 40));
    expect(intro?.end, const Duration(seconds: 100));
  });

  test('uses explicit boundaries supplied by Media3', () {
    final intro = findIntroChapter(const [
      PlaybackChapter('Opening', Duration(seconds: 10), Duration(seconds: 70)),
    ], length);
    expect(intro?.end, const Duration(seconds: 70));
  });

  test('ignores unnamed, ending, unbounded and excessively long chapters', () {
    expect(
      findIntroChapter(const [
        PlaybackChapter('Chapitre 1', Duration.zero, Duration(seconds: 20)),
        PlaybackChapter(
          'Générique de fin',
          Duration(seconds: 30),
          Duration(seconds: 70),
        ),
        PlaybackChapter(
          'Introduction',
          Duration(seconds: 70),
          Duration(minutes: 6),
        ),
        PlaybackChapter('Opening', Duration(seconds: 100)),
      ], length),
      isNull,
    );
  });
}
