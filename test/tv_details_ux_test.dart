import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_iptv/data/demo_catalog.dart';
import 'package:nova_iptv/data/local_store.dart';
import 'package:nova_iptv/data/source_repository.dart';
import 'package:nova_iptv/domain/models.dart';
import 'package:nova_iptv/domain/source_models.dart';
import 'package:nova_iptv/sources/iptv_client.dart';
import 'package:nova_iptv/state/app_controller.dart';
import 'package:nova_iptv/state/source_controller.dart';
import 'package:nova_iptv/ui/tv/tv_details.dart';
import 'package:nova_iptv/ui/tv/tv_widgets.dart';

void main() {
  testWidgets('TV movie actions stay above the full scrollable synopsis', (
    tester,
  ) async {
    final movie = demoCatalog
        .firstWhere((item) => item.kind == MediaKind.movie)
        .copyWith(
          description: List.filled(
            45,
            'Un long synopsis accompagne ce film pour raconter son histoire.',
          ).join(' '),
        );
    final app = await _mount(tester, movie);
    final primary = find.byKey(const ValueKey('tv-details-primary'));
    final initialTop = tester.getTopLeft(primary).dy;
    expect(find.text('Lire le film'), findsOneWidget);
    expect(tester.getBottomRight(primary).dy, lessThan(540));
    await tester.tap(find.text('Ajouter aux favoris'));
    await tester.pumpAndSettle();
    expect(app.favorites, contains(movie.id));
    expect(find.text('Dans les favoris'), findsOneWidget);
    final synopsis = find.byKey(const ValueKey('tv-movie-synopsis'));
    expect(synopsis, findsOneWidget);
    expect(find.text('Lire la suite'), findsNothing);
    expect(tester.widget<Text>(find.text(movie.description)).maxLines, isNull);
    await tester.drag(synopsis, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SingleChildScrollView>(synopsis).controller!.offset,
      greaterThan(0),
    );
    expect(tester.getTopLeft(primary).dy, initialTop);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV watched control is reached with right and can be unchecked', (
    tester,
  ) async {
    final series = demoCatalog
        .firstWhere((item) => item.kind == MediaKind.series)
        .copyWith(
          description: 'Synopsis.',
          seasons: [
            DemoSeason(
              number: 1,
              episodes: [
                for (var index = 1; index <= 2; index++)
                  DemoEpisode(
                    id: 'focus-$index',
                    title: 'Focus $index',
                    number: index,
                    durationMinutes: 24,
                  ),
              ],
            ),
          ],
        );
    final app = await _mount(tester, series);
    final first = find.byKey(const ValueKey('tv-episode-focus-1'));
    final second = find.byKey(const ValueKey('tv-episode-focus-2'));
    final firstRow = tester.widget<TvTile>(first).focusNode!;
    final secondRow = tester.widget<TvTile>(second).focusNode!;
    final watch = find.descendant(
      of: first,
      matching: find.byType(IconButton),
    );
    final watchFocus = tester.widget<IconButton>(watch).focusNode!;
    firstRow.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(secondRow.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(watchFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.progress['focus-1']?.completed, isTrue);
    expect(watchFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.progress['focus-1'], isNull);
  });

  testWidgets(
    'TV series resume action precedes synopsis and keeps distant episode visible',
    (tester) async {
      final series = demoCatalog
          .firstWhere((item) => item.kind == MediaKind.series)
          .copyWith(
            description: List.filled(
              40,
              'Cette histoire se poursuit avec plusieurs saisons et de nombreux épisodes.',
            ).join(' '),
            seasons: [
              DemoSeason(
                number: 1,
                episodes: List.generate(
                  80,
                  (index) => DemoEpisode(
                    id: 'details-episode-$index',
                    title: 'Épisode de test $index',
                    number: index + 1,
                    durationMinutes: 24,
                    description: index == 60 ? 'Synopsis de cet épisode' : '',
                    mediaUrl: 'https://example.test/$index.mp4',
                  ),
                ),
              ),
            ],
          );
      await _mount(tester, series, resumeId: 'details-episode-60');
      final resume = find.text('Reprendre l’épisode');
      expect(resume, findsOneWidget);
      expect(
        tester.getBottomRight(resume).dy,
        lessThan(tester.getTopLeft(find.text('Lire la suite')).dy),
      );
      expect(find.text('S01 · E61'), findsOneWidget);
      expect(find.text('À reprendre'), findsOneWidget);
      final episode = find.byKey(
        const ValueKey('tv-episode-details-episode-60'),
      );
      expect(tester.widget<TvTile>(episode).selected, isTrue);
      expect(find.text('Synopsis de cet épisode'), findsOneWidget);
      expect(
        tester.getBottomRight(find.text('Épisode de test 60')).dy,
        lessThanOrEqualTo(540),
      );
      await tester.tap(find.text('Lire la suite'));
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(resume).dy, lessThan(540));
      expect(find.text('À reprendre'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<AppController> _mount(
  WidgetTester tester,
  MediaItem original, {
  String? resumeId,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(960, 540);
  final item = original.copyWith(
    sourceId: 'details-ux',
    detailsLoaded: true,
    mediaUrl: 'https://example.test/movie.mp4',
  );
  final sources = SourceController(
    repository: MemorySourceRepository([
      SourceRecord(
        config: const SourceConfig(
          id: 'details-ux',
          name: 'Fixtures',
          kind: SourceKind.m3uUrl,
          address: 'https://example.test/list.m3u',
        ),
        catalog: SourceCatalog(items: [item]),
        programmes: const [],
        updatedAt: DateTime.utc(2026),
      ),
    ]),
    client: IptvClient(),
  );
  final app = AppController(
    store: MemoryLocalStore({
      'settings': {'animations': false},
    }),
    sources: sources,
  );
  await app.init();
  if (resumeId != null) {
    app.recordProgress(
      resumeId,
      WatchProgress(
        positionSeconds: 60,
        durationSeconds: 200,
        lastWatched: DateTime.utc(2026),
      ),
    );
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: novaTvTheme(app.settings.accent),
      home: TvDetails(controller: app, item: app.items.first),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    sources.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  return app;
}
