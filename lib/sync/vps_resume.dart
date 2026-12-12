part of 'drive_resume.dart';

typedef _VpsSession = ({String username, String code, String token});

/// Keeps the existing portable profile format while using the private VPS.
class VpsResumeSync extends DriveResumeSync {
  VpsResumeSync({
    required super.store,
    required super.secrets,
    super.client,
    this.endpoint = 'https://151.242.159.161/nova-sync/',
  }) : super(television: false, openBrowser: _unusedBrowser);

  static Future<void> _unusedBrowser(Uri _) async {}

  final String endpoint;
  final _sessions = <String, _VpsSession>{};
  final _syncTimes = <String, DateTime>{};
  _VpsSession? _pending;

  @override
  bool get connected => _sessions.isNotEmpty;

  String? usernameFor(String profile) => _sessions[profile]?.username;
  DateTime? lastSyncFor(String profile) => _syncTimes[profile];

  @override
  Future<void> _load() async {
    try {
      final blob = (await _store.load())['encrypted'];
      if (blob is! String) return;
      final data = _object(await _secrets.unprotect(base64Decode(blob)));
      final device = data['device'];
      if (device is String && _hex.hasMatch(device)) _device = device;
      final sessions = data['sessions'];
      if (sessions is Map<String, dynamic>) {
        for (final entry in sessions.entries.take(20)) {
          final session = entry.value;
          if (session is! Map<String, dynamic>) continue;
          final username = session['username'];
          final code = session['code'];
          final token = session['token'];
          if (username is String &&
              code is String &&
              _hex.hasMatch(code) &&
              token is String &&
              _digest.hasMatch(token)) {
            _sessions[entry.key] = (
              username: username,
              code: code,
              token: token,
            );
            _profiles[entry.key] = code;
          }
        }
      }
    } catch (_) {
      problem = 'La connexion NOVA enregistrée ne peut pas être ouverte.';
    }
    _notify();
  }

  @override
  Future<void> _save() async {
    final data = jsonEncode({
      'device': _device,
      'sessions': {
        for (final entry in _sessions.entries)
          entry.key: {
            'username': entry.value.username,
            'code': entry.value.code,
            'token': entry.value.token,
          },
      },
    });
    await _store.save({
      'encrypted': base64Encode(await _secrets.protect(data)),
    });
  }

  @override
  Future<void> _operation(Future<void> Function() work) async {
    if (_busy || _disposed) return;
    _busy = true;
    problem = null;
    _notify();
    try {
      await work();
    } on DriveSyncException catch (error) {
      problem = error.message;
    } catch (_) {
      problem = 'Le serveur NOVA est indisponible. Vos données locales sont conservées.';
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<Map<String, dynamic>> _api(
    String route,
    Map<String, dynamic> data, {
    String? token,
  }) async {
    final request = http.Request('POST', Uri.parse(endpoint).resolve(route))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(data);
    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    final (status, raw) = await _send(request);
    if (status == 409) {
      throw const DriveSyncException(
        'Identifiant déjà utilisé. Connectez-vous à ce compte.',
      );
    }
    if (status == 401) {
      throw const DriveSyncException(
        'Identifiant ou mot de passe incorrect, ou session expirée.',
      );
    }
    if (status == 429) {
      throw const DriveSyncException(
        'Trop de tentatives. Réessayez dans quelques minutes.',
      );
    }
    if (status == 400) {
      throw const DriveSyncException(
        'Vérifiez l’identifiant et le mot de passe.',
      );
    }
    if (status != 200) {
      throw const DriveSyncException('Le serveur NOVA est indisponible.');
    }
    return _object(raw);
  }

  Future<String?> authenticate(
    String name,
    String password, {
    required bool create,
  }) async {
    String? code;
    await _operation(() async {
      _pending = null;
      final reply = await _api(create ? 'register' : 'login', {
        'username': name.trim(),
        'password': password,
      });
      final account = reply['code'];
      final token = reply['token'];
      if (account is! String ||
          !isDriveProfileCode(account) ||
          token is! String ||
          !_digest.hasMatch(token)) {
        throw const DriveSyncException('Réponse du serveur NOVA invalide.');
      }
      _pending = (
        username: name.trim().toLowerCase(),
        code: account,
        token: token,
      );
      code = account;
    });
    return code;
  }

  @override
  Future<void> bind(String profile, String code) => _operation(() async {
    final account = _pending;
    if (account == null || account.code != code) return;
    _pending = null;
    final previous = _profiles.keys
        .where((key) => _profiles[key] == code)
        .toList();
    for (final key in previous) {
      _profiles.remove(key);
      _sessions.remove(key);
      _syncTimes.remove(key);
    }
    _profiles[profile] = code;
    _sessions[profile] = account;
    await _save();
  });

  Future<void> disconnectProfile(String profile) => _operation(() async {
    final account = _sessions[profile];
    if (account == null) return;
    try {
      await _api('logout', {}, token: account.token);
    } finally {
      _profiles.remove(profile);
      _sessions.remove(profile);
      _syncTimes.remove(profile);
      lastSync = null;
      await _save();
    }
  });

  @override
  Future<void> sync(
    String profile,
    Future<Map<String, DriveResumeEntry>?> Function(
      String code,
      Map<String, DriveResumeEntry> remote,
    )
    merge,
  ) => _operation(() async {
    final account = _sessions[profile];
    if (account == null) return;
    final code = account.code;
    final reply = await _api('read', {}, token: account.token);
    if (_disposed) return;
    final remote = <String, DriveResumeEntry>{};
    Map<String, dynamic>? shared;
    DateTime? sharedTime;
    final now = DateTime.now();
    for (final snapshot in (reply['snapshots'] as List? ?? []).take(16)) {
      if (snapshot is! Map) continue;
      final candidate = snapshot['profile'];
      if (candidate is Map<String, dynamic> &&
          candidate['data'] is Map<String, dynamic>) {
        final date = DateTime.tryParse('${candidate['updatedAt']}');
        if (date != null &&
            !date.isAfter(now.add(const Duration(minutes: 5))) &&
            (sharedTime == null || date.isAfter(sharedTime))) {
          shared = candidate;
          sharedTime = date;
        }
      }
      final entries = snapshot['entries'];
      if (entries is! Map) continue;
      for (final entry in entries.entries.take(600)) {
        final key = entry.key;
        if (key is! String || !_digest.hasMatch(key)) continue;
        final value = DriveResumeEntry.fromJson(entry.value, now);
        if (value == null) continue;
        final before = remote[key];
        if (before == null ||
            value.progress.lastWatched.isAfter(before.progress.lastWatched) ||
            (value.reset &&
                value.progress.lastWatched.isAtSameMomentAs(
                  before.progress.lastWatched,
                ))) {
          remote[key] = value;
        }
      }
    }
    final sharedProfile = await exchangeProfile?.call(code, shared);
    final local = await merge(code, remote);
    if (_disposed || local == null) return;
    final entries = local.entries.toList()
      ..sort(
        (a, b) => b.value.progress.lastWatched.compareTo(
          a.value.progress.lastWatched,
        ),
      );
    final changedEntries = <String, Map<String, dynamic>>{};
    for (final entry in entries.take(600)) {
      final before = remote[entry.key];
      if (identical(before, entry.value)) continue;
      final value = entry.value.toJson();
      if (before == null || !mapEquals(before.toJson(), value)) {
        changedEntries[entry.key] = value;
      }
    }
    final changedProfile =
        sharedProfile != null &&
        jsonEncode(sharedProfile) != jsonEncode(shared);
    if (changedProfile || changedEntries.isNotEmpty) {
      // The server merges with the current account snapshot, including writes
      // from other devices that arrived after this client's read.
      await _api('write', {
        'device': _device,
        'snapshot': {
          if (changedProfile) 'profile': sharedProfile,
          'entries': changedEntries,
        },
      }, token: account.token);
    }
    _syncTimes[profile] = lastSync = DateTime.now();
  });
}
