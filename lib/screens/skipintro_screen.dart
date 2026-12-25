import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:ogplayer_flutter/ogplayer_flutter.dart';

import '../chip_row.dart';
import '../event_log.dart';
import '../theme.dart';

/// Skip intro & chapters: one list of markers on the media item gives the
/// viewer a button to skip the intro and the credits, a gap in the seek bar
/// where a chapter starts, and the chapter's title in the seek preview.
class SkipIntroDemo extends StatefulWidget {
  const SkipIntroDemo({super.key});

  @override
  State<SkipIntroDemo> createState() => _SkipIntroDemoState();
}

/// The parts of Tears of Steel. In your app these times come from your
/// backend.
const _markers = [
  OGMarker.intro(startMs: 0, endMs: 25000),
  OGMarker.credits(startMs: 590000, endMs: 705000),
  OGMarker.chapter(startMs: 0, title: 'Opening'),
  OGMarker.chapter(startMs: 25000, title: 'The Bridge'),
  OGMarker.chapter(startMs: 50000, title: 'Control Room'),
  OGMarker.chapter(startMs: 130000, title: 'The Rooftop'),
  OGMarker.chapter(startMs: 230000, title: 'The Plan'),
  OGMarker.chapter(startMs: 330000, title: 'Second Chance'),
  OGMarker.chapter(startMs: 440000, title: 'The Attack'),
  OGMarker.chapter(startMs: 510000, title: 'Face to Face'),
  OGMarker.chapter(startMs: 590000, title: 'Credits'),
  OGMarker.chapter(startMs: 705000, title: 'Epilogue'),
];

/// Two episodes, both Tears of Steel: the first one ends with the "Up next"
/// card.
final _episodes = [
  for (final title in ['Episode 1', 'Episode 2'])
    OGMediaItem(
      url: 'https://media.ogplayer.tv/tos/master.m3u8',
      streamType: OGStreamType.vod,
      title: title,
      thumbnailTrackUrl:
          'https://media.ogplayer.tv/tos/storyboard/storyboard.vtt',
      markers: _markers,
    ),
];

/// Set for the "Up next" card, the style is the skip button's too.
const _brandedCard = OGCardStyle(
  backgroundColor: '#F6C445',
  textColor: '#131313',
  textSize: 14,
  cornerRadius: 24,
  paddingHorizontal: 18,
  slot: OverlaySlot.bottomStart,
);

enum _Mode {
  standard(
    'Default',
    OGUIConfig(),
    '“Skip intro” stays for 10 seconds, then comes back with the controls. '
        'Drag along the seek bar to see the chapters. The credits can be '
        'skipped too, and near the end the “Up next” card leads to the '
        'second episode. Both episodes are Tears of Steel.',
  ),
  branded(
    'Branded',
    OGUIConfig(upNextStyle: _brandedCard),
    'The skip button and the “Up next” card in a look of your own: here a '
        'yellow pill on the left.',
  ),
  off(
    'Off',
    OGUIConfig(showSkipButton: false, showChapters: false),
    'No skip button and no chapters, just the plain seek bar. The “Up next” '
        'card still shows near the end.',
  );

  const _Mode(this.label, this.uiConfig, this.explainer);

  final String label;
  final OGUIConfig uiConfig;
  final String explainer;
}

class _SkipIntroDemoState extends State<SkipIntroDemo> {
  final _log = EventLogState();
  bool _isFullscreen = false;
  _Mode _mode = _Mode.standard;

  @override
  void dispose() {
    _log.dispose();
    super.dispose();
  }

  void _onAnalyticsEvent(OGAnalyticsEvent event) => _log.add(switch (event) {
    MarkerSkippedEvent(:final markerType, :final fromMs, :final toMs) =>
      'MarkerSkipped: ${markerType.name}, $fromMs → $toMs ms',
    _ => 'analytics: ${event.description ?? event}',
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: InkColors.background,
      // Native parity: the Android demos have no top bar at all; the iOS
      // demos show the navigation bar outside fullscreen.
      appBar: (_isFullscreen || Platform.isAndroid)
          ? null
          : AppBar(
              backgroundColor: InkColors.background,
              title: const Text(
                'Skip intro & chapters',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
      body: SafeArea(
        top: !_isFullscreen,
        bottom: !_isFullscreen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: OGPlayerView(
                playlist: _episodes,
                uiConfig: _mode.uiConfig,
                autoplay: true,
                autoFullscreenOnRotate: true,
                onFullscreenChanged: (isFullscreen) =>
                    setState(() => _isFullscreen = isFullscreen),
                onPlaylistItemChanged: (index, title) =>
                    _log.add('onPlaylistItemChanged: #$index · $title'),
                onStateChanged: (state) =>
                    _log.add('onStateChanged: ${state.name}'),
                onSeekCompleted: (positionMs) =>
                    _log.add('onSeekCompleted: ${positionMs ~/ 1000}s'),
                onPlaybackCompleted: () => _log.add('onPlaybackCompleted'),
                onError: (error) => _log.add('onError: $error'),
                onAnalyticsEvent: _onAnalyticsEvent,
              ),
            ),
            if (!_isFullscreen) ...[
              ScenarioChips(
                labels: [for (final mode in _Mode.values) mode.label],
                selected: _mode.index,
                onSelected: (index) =>
                    setState(() => _mode = _Mode.values[index]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Text(
                  _mode.explainer,
                  style: const TextStyle(
                    color: InkColors.description,
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(child: EventLogView(_log)),
            ],
          ],
        ),
      ),
    );
  }
}
