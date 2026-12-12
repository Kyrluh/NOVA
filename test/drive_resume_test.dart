import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nova_iptv/data/local_store.dart';
import 'package:nova_iptv/data/secret_store.dart';
import 'package:nova_iptv/data/source_repository.dart';
import 'package:nova_iptv/domain/source_models.dart';
import 'package:nova_iptv/domain/models.dart';
import 'package:nova_iptv/sources/iptv_client.dart';
import 'package:nova_iptv/state/app_controller.dart';
import 'package:nova_iptv/state/source_controller.dart';
import 'package:nova_iptv/sync/drive_resume.dart';

const _scope = 'https://www.googleapis.com/auth/drive.appdata';
const _clientId = 'fixture-client.apps.googleusercontent.com';
const _secret = 'fixture-secret';

void main() {
  test(
    'VPS sync restores the bearer session and applies an incoming reset',
    () async {
      final code = 'c' * 32;
      final token = 'a' * 64;
      final media = 'b' * 64;
      final reset = DriveResumeEntry.reset(DateTime.now());
      final store = MemoryLocalStore();
      final calls = <String>[];
      final client = MockClient((request) async {
        expect(request.url.scheme, 'https');
        final route = request.url.pathSegments.last;
        calls.add(route);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (route == 'login') {
          expect(body, {'username': 'NOVA-Test', 'password': 'test password'});
          return http.Response(jsonEncode({'code': code, 'token': token}), 200);
        }
        expect(request.headers['Authorization'], 'Bearer $token');
        if (route == 'read') {
          return http.Response(
            jsonEncode({
              'snapshots': [
                {
                  'entries': {media: reset.toJson()},
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      final first = VpsResumeSync(
        store: store,
        secrets: _TestSecretStore(),
        client: client,
      );
      await first.init();
      expect(
        await first.authenticate('NOVA-Test', 'test password', create: false),
        code,
      );
      await first.bind('main', code);
      expect(jsonEncode(await store.load()), isNot(contains('test password')));
      final restored = VpsResumeSync(
        store: store,
        secrets: _TestSecretStore(),
        client: client,
      );
      await restored.init();
      expect(restored.codeFor('main'), code);
      await restored.sync('main', (account, entries) async {
        expect(account, code);
        expect(entries[media]?.reset, true);
        return entries;
      });
      expect(restored.lastSync, isNotNull);
      await restored.disconnectProfile('main');
      expect(restored.connected, false);
      expect(calls, ['login', 'read', 'logout']);
      first.dispose();
      restored.dispose();
    },
  );

  test('VPS sends only changes and retries a failed write', () async {
    final original = 'a' * 64;
    final changed = 'b' * 64;
    final entry = DriveResumeEntry.reset(DateTime.now()).toJson();
    final serverEntries = {original: entry};
    Map<String, dynamic>? serverProfile;
    var reads = 0;
    var writes = 0;
    final sync = VpsResumeSync(
      store: MemoryLocalStore(),
      secrets: _TestSecretStore(),
      client: MockClient((request) async {
        switch (request.url.pathSegments.last) {
          case 'login':
            return http.Response(
              jsonEncode({'code': 'c' * 32, 'token': 'd' * 64}),
              200,
            );
          case 'read':
            reads++;
            return http.Response(
              jsonEncode({
                'snapshots': [
                  {'entries': serverEntries, 'profile': ?serverProfile},
                ],
              }),
              200,
            );
          case 'write':
            writes++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final patch = body['snapshot'] as Map<String, dynamic>;
            if (writes <= 2) {
              expect(patch['entries'], {changed: entry});
              expect(patch.containsKey('profile'), isFalse);
              if (writes == 1) return http.Response('{}', 500);
              serverEntries[changed] = entry;
            } else {
              expect(patch['entries'], isEmpty);
              serverProfile = patch['profile'] as Map<String, dynamic>;
            }
            return http.Response('{}', 200);
          default:
            fail('Unexpected VPS request');
        }
      }),
    );
    addTearDown(sync.dispose);
    final code = await sync.authenticate(
      'NOVA-Test',
      'test password',
      create: false,
    );
    await sync.bind('main', code!);

    Future<void> synchronize() => sync.sync(
      'main',
      (_, remote) async => {
        ...remote,
        changed: DriveResumeEntry.fromJson(entry, DateTime.now())!,
      },
    );

    await synchronize();
    expect(sync.problem, isNotNull);
    expect(sync.lastSync, isNull);
    await synchronize();
    expect(sync.problem, isNull);
    await synchronize();
    expect(reads, 3);
    expect(writes, 2);

    final profile = {
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'data': {
        'favorites': [changed],
      },
    };
    sync.exchangeProfile = (_, _) => profile;
    await synchronize();
    expect(serverProfile, profile);
    await synchronize();
    expect(reads, 5);
    expect(writes, 3);
  });

  test('A synced series reset erases older episode progress but allows a new viewing', () async {
    final resetAt = DateTime.now().subtract(const Duration(minutes: 1));
    final drive = _FixtureDrive();
    const source = SourceConfig(
      id: 'local-source',
      name: 'Test',
      kind: SourceKind.xtream,
      address: 'https://example.test',
      username: 'local-user',
    );
    const episode = DemoEpisode(
      id: 'local-source:episode:31',
      title: 'Episode',
      number: 1,
      durationMinutes: 20,
    );
    const series = MediaItem(
      id: 'local-source:series:8',
      title: 'Series',
      sourceId: 'local-source',
      providerId: '8',
      kind: MediaKind.series,
      category: 'Series',
      description: '',
      year: 2026,
      durationMinutes: 20,
      palette: 0,
      subtitle: '',
      art: 0,
      detailsLoaded: true,
      seasons: [
        DemoSeason(number: 1, episodes: [episode]),
      ],
    );
    final manager = SourceController(
      repository: MemorySourceRepository([
        SourceRecord(
          config: source,
          catalog: const SourceCatalog(items: [series]),
          programmes: const [],
          updatedAt: resetAt,
        ),
      ]),
      client: IptvClient(),
    );
    final app = AppController(
      store: MemoryLocalStore(),
      sources: manager,
      driveResume: drive,
    );
    addTearDown(manager.close);
    addTearDown(app.dispose);
    await app.init();
    app.selectProfile('main');
    const namespace = ['example.test', '', 'local-user'];
    final seriesKey = driveMediaKey(drive.code, [...namespace, 'series', '8']);
    final episodeKey = driveMediaKey(drive.code, [
      ...namespace,
      'episode',
      '31',
    ]);

    WatchProgress at(DateTime time) => WatchProgress(
      positionSeconds: 120,
      durationSeconds: 1200,
      lastWatched: time,
    );
    final old = at(resetAt.subtract(const Duration(seconds: 1)));
    app.recordProgress(episode.id, old);
    expect(app.resumeItems.single.id, series.id);
    drive.enabled = true;
    drive.remote[seriesKey] = DriveResumeEntry.reset(resetAt);
    drive.remote[episodeKey] = DriveResumeEntry(old, seriesKey: seriesKey);
    await app.syncDriveResume(force: true);
    expect(app.progress[episode.id], isNull);
    expect(app.resumeItems, isEmpty);
    expect(drive.uploaded[seriesKey]?.reset, isTrue);
    expect(drive.uploaded.containsKey(episodeKey), isFalse);

    final newViewing = at(resetAt.add(const Duration(seconds: 1)));
    drive.remote[episodeKey] = DriveResumeEntry(
      newViewing,
      seriesKey: seriesKey,
    );
    await app.syncDriveResume(force: true);
    expect(app.progress[episode.id]?.positionSeconds, 120);
    expect(app.resumeItems.single.id, series.id);

    final original = app.activeProfileId;
    final importedCode = newDriveProfileCode();
    final portableSeries = driveMediaKey(importedCode, [
      'title',
      'series',
      'series',
      '2026',
    ]);
    drive.remote.clear();
    drive.remoteProfile = {
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'data': {
        'name': 'Profil importé',
        'genresConfigured': true,
        'genres': ['Animation'],
        'settings': const AppSettings().copyWith(playbackRate: 1.5).toJson(),
        'watchlist': [portableSeries],
      },
    };
    await app.associateDriveProfile(
      importedCode,
      createLocal: true,
      importExisting: true,
    );
    expect(app.activeProfile.displayName, 'Profil importé (Sync.)');
    expect(app.settings.playbackRate, 1.5);
    expect(app.watchlistItems.single.id, series.id);
    expect(app.progress[episode.id], isNull);
    expect(manager.sources.single.id, source.id);
    app.selectProfile(original, sync: false);
    expect(app.progress[episode.id]?.positionSeconds, 120);
  });

  test('Desktop OAuth rejects wrong state, exchanges via PKCE and stores only a protected envelope', () async {
    String? challenge;
    String? redirect;
    final store = MemoryLocalStore();
    final httpClient = MockClient((request) async {
      expect(request.url.toString(), 'https://oauth2.googleapis.com/token');
      expect(request.followRedirects, isFalse);
      final fields = request.bodyFields;
      expect(fields['redirect_uri'], redirect);
      expect(fields['code'], 'valid-fixture-code');
      expect(
        base64Url
            .encode(sha256.convert(utf8.encode(fields['code_verifier']!)).bytes)
            .replaceAll('=', ''),
        challenge,
      );
      return http.Response(
        jsonEncode({
          'access_token': 'short-lived-fixture',
          'refresh_token': 'refresh-fixture',
          'expires_in': 3600,
          'scope': _scope,
          'token_type': 'Bearer',
        }),
        200,
      );
    });
    final drive = DriveResumeSync(
      store: store,
      secrets: _TestSecretStore(),
      television: false,
      client: httpClient,
      openBrowser: (uri) async {
        expect(uri.host, 'accounts.google.com');
        expect(uri.queryParameters['scope'], _scope);
        expect(uri.queryParameters['code_challenge_method'], 'S256');
        expect(uri.queryParameters.containsKey('client_secret'), isFalse);
        challenge = uri.queryParameters['code_challenge'];
        redirect = uri.queryParameters['redirect_uri'];
        final local = Uri.parse(redirect!);
        expect(local.host, '127.0.0.1');
        final browser = HttpClient();
        try {
          final invalid = await (await browser.getUrl(
            local.replace(
              queryParameters: {'state': 'wrong', 'code': 'invalid'},
            ),
          )).close();
          expect(invalid.statusCode, 400);
          await invalid.drain<void>();
          final valid = await (await browser.getUrl(
            local.replace(
              queryParameters: {
                'state': uri.queryParameters['state'],
                'code': 'valid-fixture-code',
              },
            ),
          )).close();
          expect(valid.statusCode, 200);
          await valid.drain<void>();
        } finally {
          browser.close(force: true);
        }
      },
    );
    addTearDown(drive.dispose);
    await drive.connect(_clientId, _secret);
    expect(drive.connected, isTrue, reason: drive.problem);
    expect(store.data.keys, ['encrypted']);
    expect(jsonEncode(store.data), isNot(contains('refresh-fixture')));
    final code = newDriveProfileCode();
    await drive.bind('profile-a', code);
    await drive.bind('profile-b', code);
    expect(drive.codeFor('profile-a'), code);
    expect(drive.codeFor('profile-b'), isNull);
    await drive.disconnect();
    expect(store.data, isEmpty);
    expect(drive.connected, isFalse);
  });

  test('Sync merges device files and uploads only pseudonymous progress to appDataFolder', () async {
    final secrets = _TestSecretStore();
    final profile = newDriveProfileCode();
    final identity = driveMediaKey(profile, ['provider', 'movie', '123']);
    final position = WatchProgress(
      positionSeconds: 75,
      durationSeconds: 1800,
      lastWatched: DateTime.utc(2026, 11, 15),
    );
    final old = WatchProgress(
      positionSeconds: 18,
      durationSeconds: 1800,
      lastWatched: DateTime.utc(2026, 11, 14),
    );
    final scope = driveMediaKey(profile, ['profile']);
    final store = MemoryLocalStore({
      'encrypted': base64Encode(
        await secrets.protect(
          jsonEncode({
            'device': newDriveProfileCode(),
            'clientId': _clientId,
            'clientSecret': _secret,
            'refresh': 'refresh-fixture',
            'profiles': {'local-profile': profile},
          }),
        ),
      ),
    });
    var uploads = 0;
    var downloads = 0;
    var remoteVersion = '1';
    final client = MockClient((request) async {
      if (request.url.host == 'oauth2.googleapis.com') {
        expect(request.bodyFields['grant_type'], 'refresh_token');
        return http.Response(
          jsonEncode({
            'access_token': 'current-fixture',
            'expires_in': 3600,
            'token_type': 'Bearer',
          }),
          200,
        );
      }
      expect(request.url.host, 'www.googleapis.com');
      expect(request.headers['authorization'], 'Bearer current-fixture');
      if (request.url.path == '/drive/v3/files') {
        expect(request.url.queryParameters['spaces'], 'appDataFolder');
        return http.Response(
          jsonEncode({
            'files': [
              {
                'name': 'nova-resume-v1-$scope-other.json',
                'id': 'remote',
                'version': remoteVersion,
              },
              {
                'name': 'nova-resume-v1-$scope-older.json',
                'id': 'old',
                'version': '1',
              },
              {'name': 'unrelated.json', 'id': 'unrelated'},
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/drive/v3/files/remote' ||
          request.url.path == '/drive/v3/files/old') {
        downloads++;
        final entry = request.url.path.endsWith('old') ? old : position;
        return http.Response(
          jsonEncode({
            'version': 1,
            'entries': {identity: entry.toJson()},
          }),
          200,
        );
      }
      expect(request.url.path, '/upload/drive/v3/files');
      expect(request.method, 'POST');
      expect(request.body, contains('"parents":["appDataFolder"]'));
      expect(request.body, contains('"positionSeconds":75'));
      expect(request.body, isNot(contains('refresh-fixture')));
      expect(request.body, isNot(contains('local-profile')));
      expect(request.body, isNot(contains('provider')));
      expect(request.body, isNot(contains(profile)));
      uploads++;
      return http.Response('{"id":"created"}', 200);
    });
    final drive = DriveResumeSync(
      store: store,
      secrets: secrets,
      television: true,
      client: client,
      openBrowser: (_) async => fail('No browser should open'),
    );
    addTearDown(drive.dispose);
    await drive.init();
    await drive.sync('local-profile', (code, entries) async {
      expect(code, profile);
      expect(entries.keys, [identity]);
      expect(entries[identity]!.progress.positionSeconds, 75);
      return entries;
    });
    expect(drive.problem, isNull);
    expect(uploads, 1);
    expect(downloads, 2);
    await drive.sync('local-profile', (_, entries) async => entries);
    expect(downloads, 2);
    remoteVersion = '2';
    await drive.sync('local-profile', (_, entries) async => entries);
    expect(downloads, 3);
  });
}

class _TestSecretStore implements SecretStore {
  @override
  Future<Uint8List> protect(String value) async =>
      Uint8List.fromList(utf8.encode(value));

  @override
  Future<String> unprotect(Uint8List value) async => utf8.decode(value);
}

class _FixtureDrive extends DriveResumeSync {
  _FixtureDrive()
    : super(
        store: MemoryLocalStore(),
        secrets: _TestSecretStore(),
        television: false,
        openBrowser: (_) async {},
      );

  final code = newDriveProfileCode();
  final remote = <String, DriveResumeEntry>{};
  final bindings = <String, String>{};
  Map<String, dynamic>? remoteProfile;
  Map<String, DriveResumeEntry> uploaded = {};
  bool enabled = false;

  @override
  bool get connected => enabled;

  @override
  String? codeFor(String profile) =>
      bindings[profile] ?? (profile == 'main' ? code : null);

  @override
  Future<void> bind(String profile, String code) async {
    bindings[profile] = code;
  }

  @override
  Future<void> sync(
    String profile,
    Future<Map<String, DriveResumeEntry>?> Function(
      String code,
      Map<String, DriveResumeEntry> remote,
    )
    merge,
  ) async {
    final key = codeFor(profile)!;
    await exchangeProfile?.call(key, remoteProfile);
    uploaded = await merge(key, remote) ?? {};
  }
}
