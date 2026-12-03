import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import 'channel_logo.dart';
import 'channel_programme.dart';

int liveGridColumns(double width) => (width / 102).floor().clamp(1, 6);

double liveGridTileHeight(BuildContext context) =>
    124 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 40) * 4;

SliverGridDelegate liveGridDelegate(int columns, double height) =>
    SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisExtent: height,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
    );

class LiveChannelArtwork extends StatelessWidget {
  const LiveChannelArtwork({
    super.key,
    required this.controller,
    required this.channel,
  });

  final AppController controller;
  final MediaItem channel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(6),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ChannelLogo(
          title: channel.title,
          url: controller.posterFor(channel),
          size: 40,
        ),
        const SizedBox(height: 7),
        Text(
          channel.title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        ChannelProgramme(controller: controller, channel: channel),
      ],
    ),
  );
}

class LiveChannelLayoutSetting extends StatelessWidget {
  const LiveChannelLayoutSetting({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final settings = controller.settings;
    return SwitchListTile(
      key: const ValueKey('live-channel-layout-setting'),
      contentPadding: EdgeInsets.zero,
      title: const Text('Affichage TV'),
      subtitle: Text(
        settings.liveChannelGrid ? 'Grille de chaînes' : 'Liste de chaînes',
        style: const TextStyle(color: novaMuted),
      ),
      secondary: Icon(
        settings.liveChannelGrid ? Icons.grid_view : Icons.view_list,
      ),
      value: settings.liveChannelGrid,
      onChanged: (value) => controller.updateSettings(
        controller.settings.copyWith(liveChannelGrid: value),
      ),
    );
  }
}
