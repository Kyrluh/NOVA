import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../../sync/drive_resume.dart';
import '../tv/tv_source_field.dart';

class VpsResumePanel extends StatefulWidget {
  const VpsResumePanel({
    super.key,
    required this.controller,
    this.television = false,
  });

  final AppController controller;
  final bool television;

  @override
  State<VpsResumePanel> createState() => _VpsResumePanelState();
}

class _VpsResumePanelState extends State<VpsResumePanel> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _userFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _working = false;

  Future<void> _authenticate(VpsResumeSync sync, {required bool create}) async {
    final profile = widget.controller.activeProfileId;
    setState(() => _working = true);
    try {
      final code = await sync.authenticate(
        _username.text,
        _password.text,
        create: create,
      );
      if (!mounted) return;
      _password.clear();
      if (code != null && widget.controller.activeProfileId == profile) {
        await widget.controller.associateDriveProfile(
          code,
          createLocal: false,
          importExisting: !create,
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Widget _field(
    String label,
    TextEditingController controller,
    FocusNode focus, {
    required bool enabled,
    bool secret = false,
  }) {
    final decoration = InputDecoration(labelText: label, counterText: '');
    final length = secret ? 128 : 32;
    return widget.television
        ? TvSourceField(
            controller: controller,
            focusNode: focus,
            decoration: decoration,
            enabled: enabled,
            obscureText: secret,
            maxLength: length,
          )
        : TextField(
            controller: controller,
            focusNode: focus,
            decoration: decoration,
            enabled: enabled,
            obscureText: secret,
            maxLength: length,
            autocorrect: false,
            enableSuggestions: false,
          );
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _userFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller;
    final sync = app.driveResume;
    if (sync is! VpsResumeSync) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final enabled = !sync.busy && !_working;
        final profile = app.activeProfileId;
        final username = sync.usernameFor(profile);
        final linked = username != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Synchronisation NOVA'),
            const SizedBox(height: 8),
            const Text(
              'Utilisez le même compte sur vos appareils pour retrouver votre profil, vos listes et vos reprises.',
            ),
            const SizedBox(height: 8),
            if (linked) Text('Compte connecté · $username'),
            if (!linked) ...[
              const Text(
                'Identifiant de 3 à 32 caractères (lettres, chiffres, point, tiret ou tiret bas). Mot de passe de 8 à 128 caractères.',
              ),
              _field('Identifiant', _username, _userFocus, enabled: enabled),
              _field(
                'Mot de passe',
                _password,
                _passwordFocus,
                enabled: enabled,
                secret: true,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: enabled
                        ? () => _authenticate(sync, create: false)
                        : null,
                    child: const Text('Se connecter et fusionner'),
                  ),
                  OutlinedButton(
                    onPressed: enabled
                        ? () => _authenticate(sync, create: true)
                        : null,
                    child: const Text('Créer un compte'),
                  ),
                ],
              ),
            ],
            if (linked)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: enabled
                        ? () => app.syncDriveResume(force: true)
                        : null,
                    child: const Text('Synchroniser maintenant'),
                  ),
                  TextButton(
                    onPressed: enabled
                        ? () => sync.disconnectProfile(profile)
                        : null,
                    child: const Text('Se déconnecter'),
                  ),
                ],
              ),
            if (!enabled) const LinearProgressIndicator(),
            if (sync.problem case final problem?) Text(problem),
            if (sync.lastSyncFor(profile) case final date?)
              Text(
                'Dernière synchronisation · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(date.toLocal()))}',
              ),
          ],
        );
      },
    );
  }
}
