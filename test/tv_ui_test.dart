import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_iptv/app.dart';
import 'package:nova_iptv/data/demo_catalog.dart';
import 'package:nova_iptv/data/local_store.dart';
import 'package:nova_iptv/data/source_repository.dart';
import 'package:nova_iptv/domain/models.dart';
import 'package:nova_iptv/domain/catalog_preferences.dart';
import 'package:nova_iptv/domain/source_models.dart';
import 'package:nova_iptv/sources/iptv_client.dart';
import 'package:nova_iptv/state/app_controller.dart';
import 'package:nova_iptv/state/source_controller.dart';
import 'package:nova_iptv/ui/tv/tv_catalog.dart';
import 'package:nova_iptv/ui/tv/tv_details.dart';
import 'package:nova_iptv/ui/tv/tv_live.dart';
import 'package:nova_iptv/ui/tv/tv_widgets.dart';
import 'package:nova_iptv/ui/pages/details_dialog.dart';

void main() {
  testWidgets('TV watchlist adds, opens and removes a film from its details', (
    tester,
  ) async {
    final app = await _start(tester);
    await tester.tap(find.byKey(const ValueKey('tv-nav-movies')));
    await tester.pumpAndSettle();
    final card = find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key as ValueKey<String>).value.startsWith('tv-card-'),
        )
        .hitTestable()
        .first;
    await tester.tap(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter à Ma liste'));
    await tester.pumpAndSettle();
    expect(app.watchlistItems, hasLength(1));
    expect(app.favorites, isEmpty);
    final film = app.watchlistItems.single;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final list = find.byKey(const ValueKey('tv-nav-watchlist'));
    final navigation = find
        .ancestor(
          of: find.byKey(const ValueKey('tv-nav-movies')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(navigation, const Offset(0, -210));
    await tester.pumpAndSettle();
    expect(list.hitTestable(), findsOneWidget);
    await tester.tap(list.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<TvCatalog>(find.byType(TvCatalog)).items, [film]);
    final saved = find.byKey(ValueKey('tv-card-${film.id}'));
    expect(saved.hitTestable(), findsOneWidget);
    await tester.tap(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer de Ma liste'));
    await tester.pumpAndSettle();
    expect(app.watchlistItems, isEmpty);
  });

  for (final grid in [false, true]) {
    testWidgets(
      'TV entry reveals and focuses the requested channel (grid: $grid)',
      (tester) async {
        final app = await _start(tester);
        app.updateSettings(app.settings.copyWith(liveChannelGrid: grid));
        final channels = app.items
            .where((item) => item.kind == MediaKind.live)
            .toList();
        expect(channels.length, greaterThan(1));
        for (final requested in [null, channels.last.id]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: novaTvTheme(app.settings.accent),
              home: Scaffold(
                body: TvLive(
                  key: ValueKey(requested),
                  controller: app,
                  nativeReady: false,
                  initialChannelId: requested,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final expected = requested ?? channels.first.id;
          final row = find.byKey(ValueKey('tv-channel-$expected'));
          expect(row.hitTestable(), findsOneWidget);
          expect(tester.widget<TvTile>(row).focusNode?.hasFocus, isTrue);
          expect(tester.widget<TvTile>(row).selected, isTrue);
          final channelGrid = find.byKey(
            const ValueKey('tv-live-channel-grid'),
          );
          expect(channelGrid, grid ? findsOneWidget : findsNothing);
          if (grid) {
            expect(tester.getSize(channelGrid).width, greaterThan(900));
            expect(find.text('Regarder'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
  testWidgets(
    'TV header utilities and grouped settings return to the current catalogue',
    (tester) async {
      await _start(tester);
      for (final id in ['search', 'sources', 'profile', 'settings']) {
        final button = find.byKey(ValueKey('tv-header-$id'));
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.getRect(button).bottom, lessThan(540));
      }
      await tester.tap(find.byKey(const ValueKey('tv-nav-movies')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tv-header-settings')));
      await tester.pumpAndSettle();
      expect(find.text('Profil et envies'), findsOneWidget);
      expect(find.text('Bibliothèque et affichage'), findsOneWidget);
      expect(find.text('Sources et guide TV'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tv-settings-library')));
      await tester.pumpAndSettle();
      expect(find.text('Affiches par ligne · Films et Séries'), findsOneWidget);
      final layout = find.byKey(const ValueKey('live-channel-layout-setting'));
      expect(tester.widget<SwitchListTile>(layout).value, isFalse);
      await tester.ensureVisible(layout);
      await tester.tap(layout);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(layout).value, isTrue);
      expect(find.text('Tri, langues et catégories'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tv-settings-library')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TvCatalog), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-nav-movies')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TV Back returns from a platform catalogue to its selected platform tile',
    (tester) async {
      await _start(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-platforms')));
      await tester.pumpAndSettle();
      final netflix = find.byKey(const ValueKey('tv-platform-netflix'));
      await tester.tap(netflix);
      await tester.pumpAndSettle();
      expect(find.text('Toutes les plateformes'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(netflix, findsOneWidget);
      expect(find.text('Toutes les plateformes'), findsNothing);
      expect(tester.widget<TvTile>(netflix).focusNode!.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'TV catalog input survives playback progress and invalidates for changed sorting',
    (tester) async {
      final app = await _start(tester);
      await tester.tap(find.byKey(const ValueKey('tv-nav-movies')));
      await tester.pumpAndSettle();
      final before = tester.widget<TvCatalog>(find.byType(TvCatalog)).items;
      app.recordProgress(
        before.first.id,
        WatchProgress(
          positionSeconds: 30,
          durationSeconds: 200,
          lastWatched: DateTime.utc(2026),
        ),
      );
      await app.flush();
      await tester.pumpAndSettle();
      expect(
        identical(
          tester.widget<TvCatalog>(find.byType(TvCatalog)).items,
          before,
        ),
        isTrue,
      );
      app.updateCatalogPreferences(
        app.catalogPreferences.copyWithRule(
          MediaKind.movie,
          app.catalogPreferences
              .ruleFor(MediaKind.movie)
              .copyWith(order: CatalogOrder.titleAsc),
        ),
      );
      await app.flush();
      await tester.pumpAndSettle();
      expect(
        identical(
          tester.widget<TvCatalog>(find.byType(TvCatalog)).items,
          before,
        ),
        isFalse,
      );
    },
  );
  for (final television in [false, true]) {
    testWidgets(
      'Resume reveals a distant episode and follows progress (${television ? "TV" : "shared"})',
      (tester) async {
        final series = demoCatalog
            .firstWhere((i) => i.kind == MediaKind.series)
            .copyWith(
              seasons: [
                DemoSeason(
                  number: 1,
                  episodes: List.generate(
                    80,
                    (i) => DemoEpisode(
                      id: 'resume-$i',
                      title: 'Episode test $i',
                      number: i + 1,
                      durationMinutes: 24,
                      mediaUrl: 'https://example.test/$i.mp4',
                    ),
                  ),
                ),
              ],
            );
        final app = await _start(tester, series: series);
        void progress(int index, int day, {bool completed = false}) =>
            app.recordProgress(
              'resume-$index',
              WatchProgress(
                positionSeconds: completed ? 200 : 60,
                durationSeconds: 200,
                lastWatched: DateTime.utc(2026, 1, day),
                completed: completed,
              ),
            );
        progress(4, 1);
        progress(60, 2);
        final item = app.items.firstWhere((i) => i.kind == MediaKind.series);
        await tester.pumpWidget(
          MaterialApp(
            theme: novaTvTheme(app.settings.accent),
            home: television
                ? TvDetails(controller: app, item: item)
                : Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => showMediaDetails(
                          context,
                          controller: app,
                          item: item,
                          onPlay: (_, _, _) {},
                        ),
                        child: const Text('Open details'),
                      ),
                    ),
                  ),
          ),
        );
        if (!television) await tester.tap(find.text('Open details'));
        await tester.pumpAndSettle();
        void checkTarget(int index) {
          expect(find.textContaining('À reprendre'), findsOneWidget);
          final title = find.text('Episode test $index');
          expect(title, findsOneWidget);
          final rect = tester.getRect(title);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(540));
          if (television) {
            expect(
              tester
                  .widget<TvTile>(
                    find.byKey(ValueKey('tv-episode-resume-$index')),
                  )
                  .selected,
              isTrue,
            );
          } else {
            expect(
              tester
                  .widget<ListTile>(
                    find.ancestor(of: title, matching: find.byType(ListTile)),
                  )
                  .selected,
              isTrue,
            );
          }
        }

        checkTarget(60);
        progress(2, 3);
        await tester.pumpAndSettle();
        checkTarget(2);
        progress(2, 4, completed: true);
        await tester.pumpAndSettle();
        expect(find.textContaining('À reprendre'), findsNothing);
        if (television) {
          expect(
            tester
                .widgetList<TvTile>(find.byType(TvTile))
                .where((tile) => tile.selected),
            isEmpty,
          );
        } else {
          expect(
            tester
                .widgetList<ListTile>(find.byType(ListTile))
                .where((tile) => tile.selected),
            isEmpty,
          );
        }
        await app.flush();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'TV series details select the season and resume the episode already in progress',
    (tester) async {
      final app = await _start(
        tester,
        series: demoCatalog
            .firstWhere((i) => i.kind == MediaKind.series)
            .copyWith(
              seasons: const [
                DemoSeason(
                  number: 1,
                  episodes: [
                    DemoEpisode(
                      id: 'tv-episode-one',
                      title: 'Premier épisode',
                      number: 1,
                      durationMinutes: 24,
                      mediaUrl: 'https://example.test/1.mp4',
                    ),
                  ],
                ),
                DemoSeason(
                  number: 2,
                  episodes: [
                    DemoEpisode(
                      id: 'tv-episode-two',
                      title: 'Épisode en cours',
                      number: 9,
                      durationMinutes: 24,
                      mediaUrl: 'https://example.test/2.mp4',
                    ),
                  ],
                ),
              ],
            ),
      );
      app.recordProgress(
        'tv-episode-two',
        WatchProgress(
          positionSeconds: 90,
          durationSeconds: 200,
          lastWatched: DateTime.utc(2026),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: novaTvTheme(app.settings.accent),
          home: TvDetails(
            controller: app,
            item: app.items.firstWhere((i) => i.kind == MediaKind.series),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Saison 2'), findsOneWidget);
      expect(find.text('Épisode en cours'), findsOneWidget);
      expect(find.text('Premier épisode'), findsNothing);
      expect(
        Focus.of(tester.element(find.text('Reprendre l’épisode'))).hasFocus,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'TV application navigates with D-pad and Select from live to films and movie details',
    (tester) async {
      await _start(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TvLive), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TvCatalog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('tv-card-${demoCatalog.first.id}'));
      for (
        var n = 0;
        n < 3 && tester.widget<TvTile>(card).focusNode?.hasFocus != true;
        n++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(tester.widget<TvTile>(card).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TvDetails), findsOneWidget);
      expect(find.text('Lire le film'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TV layouts stay usable at HD and full HD logical sizes with sources and platforms reachable',
    (tester) async {
      await _start(tester);
      for (final size in [
        const Size(960, 540),
        const Size(1280, 720),
        const Size(720, 400),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mobile-navigation')), findsNothing);
        expect(tester.takeException(), isNull);
      }
      for (var n = 0; n < 10; n++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add-source')), findsOneWidget);
      for (var n = 0; n < 6; n++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<AppController> _start(WidgetTester tester, {MediaItem? series}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(960, 540);
  final sources = SourceController(
    repository: MemorySourceRepository([
      SourceRecord(
        config: const SourceConfig(
          id: 'tv',
          name: 'TV fixtures',
          kind: SourceKind.m3uUrl,
          address: 'https://example.test/list.m3u',
        ),
        catalog: SourceCatalog(
          items: demoCatalog.map((original) {
            final i = original.kind == MediaKind.series && series != null
                ? series
                : original;
            return i.copyWith(
              sourceId: 'tv',
              detailsLoaded: true,
              mediaUrl: i.kind == MediaKind.live
                  ? null
                  : 'https://example.test/video.mp4',
            );
          }).toList(),
        ),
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
  await tester.pumpWidget(
    NovaApp(
      controller: app,
      nativeReady: false,
      manageWindow: false,
      television: true,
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
