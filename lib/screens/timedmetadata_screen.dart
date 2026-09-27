import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:ogplayer_flutter/ogplayer_flutter.dart';

import '../event_log.dart';
import '../theme.dart';

/// Timed metadata: the cues a stream carries on its own timeline reach the
/// app through onTimedMetadata as the playhead crosses them. Every cue lands
/// in the cue list (newest first) and in the event log.
///
/// The "Ad break" chip over the player and the tracking beacons in the list
/// are this screen's own code, driven ONLY by the ad-break cue (startMs +
/// durationMs) and the position onProgress reports — the work an SSAI
/// tracking SDK does in your app. Seek back before 0:40 and the cues fire
/// again.
class TimedMetadataDemo extends StatefulWidget {
  const TimedMetadataDemo({super.key});

  @override
  State<TimedMetadataDemo> createState() => _TimedMetadataDemoState();
}

// Tears of Steel with cues the way a packager writes them: ID3 program info
// at 0:02, a 10 s ad break at 0:40 (an EXT-X-DATERANGE carrying SCTE-35), an
// ID3 chapter at 1:05 and a DATERANGE chapter at 1:15. MPEG-TS segments: the
// ID3 tags ride in the transport stream; the ad break and chapter 3 are
// EXT-X-DATERANGE tags in the playlist.
const _item = OGMediaItem(
  url: 'https://media.ogplayer.tv/tos-metadata/hls-ts/master.m3u8',
  streamType: OGStreamType.vod,
);

// One audio track and no subtitles: the buttons that would open an empty
// menu are hidden; the quality ladder stays.
const _uiConfig = OGUIConfig(
  showSubtitleButton: false,
  showAudioTrackButton: false,
);

/// A DATERANGE of this CLASS, or any cue carrying SCTE-35, is an ad break.
const _adBreakClass = 'urn:ogplayer:demo:ad-break';

/// The beacons a tracked ad fires between start and complete.
const _quartiles = [
  (0.25, 'firstQuartile'),
  (0.5, 'midpoint'),
  (0.75, 'thirdQuartile'),
];

/// onProgress ticks every 250 ms; a bigger step than this is a seek.
const _stepMs = 1500;

/// Shown in the duration column instead of the key fields.
const _durationFields = {'START-DATE', 'DURATION', 'PLANNED-DURATION'};

/// The fields a reader looks for first; the rest follow alphabetically.
const _fieldOrder = ['CLASS', 'X-TITLE', 'TIT2', 'TXXX:chapter', 'ID'];

enum _RowKind { cue, adBreak, beacon }

class _CueRow {
  const _CueRow(
    this.atMs,
    this.type,
    this.parts, {
    this.durationMs,
    this.kind = _RowKind.cue,
  });

  final int atMs;
  final String type;
  final List<(String, String)> parts;
  final int? durationMs;
  final _RowKind kind;
}

/// One ad break, however many cues announce it (a DATERANGE and a SCTE-35
/// emsg over the same range are one break). [fired] holds the beacons sent
/// since the playhead entered it; null while outside.
class _AdBreak {
  _AdBreak(this.startMs, this.endMs, this.name);

  final int startMs;
  final int endMs;
  String name;
  Set<String>? fired;
}

String _clock(int ms) {
  final s = (ms < 0 ? 0 : ms) / 1000;
  return '${s ~/ 60}:${(s % 60).toStringAsFixed(1).padLeft(4, '0')}';
}

String _short(String v, int n) => v.length > n ? '${v.substring(0, n)}…' : v;

bool _isAdBreak(OGTimedMetadata m) => switch (m.type) {
  OGTimedMetadataType.dateRange =>
    m.fields['CLASS'] == _adBreakClass ||
        m.fields.keys.any((k) => k.startsWith('SCTE35-')),
  OGTimedMetadataType.emsg => (m.schemeIdUri ?? '').toLowerCase().contains(
    'scte35',
  ),
  OGTimedMetadataType.id3 => false,
};

/// The key fields of a cue: an emsg's scheme and payload size, every other
/// cue's text fields (the start and durations go to the duration column).
List<(String, String)> _keyFields(OGTimedMetadata m) {
  if (m.type == OGTimedMetadataType.emsg) {
    final data = m.messageData;
    return [
      ('scheme', m.schemeIdUri ?? '—'),
      if (m.value != null) ('value', m.value!),
      if (m.id != null) ('id', m.id!),
      ('message', data == null ? 'none' : '${data.length} bytes'),
    ];
  }
  int rank(String k) {
    final i = _fieldOrder.indexOf(k);
    return i < 0 ? _fieldOrder.length : i;
  }

  final keys = m.fields.keys.where((k) => !_durationFields.contains(k)).toList()
    ..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.compareTo(b);
    });
  return [
    for (final k in keys)
      (k, _short(m.fields[k]!, k.startsWith('SCTE35-') ? 18 : 40)),
  ];
}

/// The whole cue, for the event log.
String _describe(OGTimedMetadata m) {
  final parts = [
    'type=${m.type.wireName}',
    if (m.id != null) 'id=${m.id}',
    'startMs=${m.startMs}',
    if (m.durationMs != null) 'durationMs=${m.durationMs}',
    if (m.wallClockMs != null) 'wallClockMs=${m.wallClockMs}',
    if (m.schemeIdUri != null) 'schemeIdUri=${m.schemeIdUri}',
    if (m.value != null) 'value=${m.value}',
    'fields={${m.fields.entries.map((e) => '${e.key}=${e.value}').join(', ')}}',
    if (m.messageData != null) 'messageData=${m.messageData!.length} bytes',
  ];
  return 'OGTimedMetadata(${parts.join(', ')})';
}

class _TimedMetadataDemoState extends State<TimedMetadataDemo> {
  final _log = EventLogState();
  final _rows = ValueNotifier<List<_CueRow>>(const []);

  /// The chip's countdown ("0:10"), null while the playhead is outside
  /// every ad break.
  final _adLeft = ValueNotifier<String?>(null);
  final _breaks = <_AdBreak>[];
  bool _isFullscreen = false;
  int? _lastPos;

  @override
  void initState() {
    super.initState();
    _log.add('— loading Tears of Steel (HLS · TS) —');
  }

  @override
  void dispose() {
    _log.dispose();
    _rows.dispose();
    _adLeft.dispose();
    super.dispose();
  }

  void _addRow(_CueRow row) {
    final next = [row, ..._rows.value];
    _rows.value = next.length > 60 ? next.sublist(0, 60) : next;
  }

  void _onTimedMetadata(OGTimedMetadata m) {
    _log.add('onTimedMetadata: ${_describe(m)}');
    final adBreak = _isAdBreak(m) ? _adBreakFor(m) : null;
    _addRow(
      _CueRow(
        m.startMs,
        m.type.wireName,
        _keyFields(m),
        durationMs: m.durationMs,
        kind: adBreak != null ? _RowKind.adBreak : _RowKind.cue,
      ),
    );
    // The playhead may be inside the break already.
    final pos = _lastPos;
    if (adBreak != null && pos != null) _track(pos);
  }

  /// The break this cue announces. The same break often comes on more than
  /// one carrier: cues over the same time range are one break.
  _AdBreak? _adBreakFor(OGTimedMetadata m) {
    final durationMs = m.durationMs;
    if (durationMs == null) return null; // open-ended: nothing to count down
    final endMs = m.startMs + durationMs;
    var adBreak = _breaks
        .where(
          (b) =>
              (b.startMs - m.startMs).abs() <= 500 &&
              (b.endMs - endMs).abs() <= 500,
        )
        .firstOrNull;
    if (adBreak == null) {
      adBreak = _AdBreak(m.startMs, endMs, 'SCTE-35 ${m.id ?? ''}'.trim());
      _breaks.add(adBreak);
    }
    if (m.type == OGTimedMetadataType.dateRange && m.id != null) {
      adBreak.name = m.id!;
    }
    return adBreak;
  }

  void _beacon(_AdBreak b, String name, int pos) {
    _addRow(
      _CueRow(pos, 'BEACON', [
        ('', name),
        ('break', b.name),
      ], kind: _RowKind.beacon),
    );
    _log.add('beacon: $name (${b.name}) at ${_clock(pos)}');
  }

  /// The five beacons of a tracked ad: start when the playhead enters the
  /// break, each quartile when playback crosses it, complete when playback
  /// reaches the end. A jump (a seek) crosses nothing; leaving the break by
  /// one ends the ad without a complete. Then the chip: the cue's range and
  /// the playhead, nothing else.
  void _track(int pos) {
    final prev = _lastPos ?? pos;
    _lastPos = pos;
    final played = pos >= prev && pos - prev <= _stepMs;
    _AdBreak? current;
    for (final b in _breaks) {
      final inside = pos >= b.startMs && pos < b.endMs;
      if (inside && b.fired == null) {
        b.fired = {};
        _beacon(b, 'start', pos);
      }
      final fired = b.fired;
      if (fired != null) {
        for (final (q, name) in _quartiles) {
          final at = b.startMs + q * (b.endMs - b.startMs);
          if (played && prev < at && pos >= at && !fired.contains(name)) {
            fired.add(name);
            _beacon(b, name, pos);
          }
        }
        if (!inside) {
          if (played && prev < b.endMs && pos >= b.endMs) {
            _beacon(b, 'complete', pos);
          } else {
            _addRow(
              _CueRow(pos, 'AD BREAK', [
                ('', 'left by a seek'),
                ('break', b.name),
                ('', 'no complete'),
              ], kind: _RowKind.adBreak),
            );
            _log.add('ad break ${b.name} left by a seek: no complete');
          }
          b.fired = null;
        }
      }
      if (inside) current = b;
    }
    if (current == null) {
      _adLeft.value = null;
    } else {
      final s = ((current.endMs - pos) / 1000).ceil();
      _adLeft.value = '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
    }
  }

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
                'Timed metadata',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
      body: SafeArea(
        top: !_isFullscreen,
        bottom: !_isFullscreen,
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: OGPlayerView(
                      source: _item,
                      uiConfig: _uiConfig,
                      autoplay: true,
                      autoFullscreenOnRotate: true,
                      onFullscreenChanged: (isFullscreen) =>
                          setState(() => _isFullscreen = isFullscreen),
                      onTimedMetadata: _onTimedMetadata,
                      onProgress: (progress) => _track(progress.positionMs),
                      onSeekCompleted: (positionMs) {
                        _log.add('onSeekCompleted: ${positionMs}ms');
                        _track(positionMs);
                      },
                      onStateChanged: (state) =>
                          _log.add('onStateChanged: ${state.name}'),
                      onPlaybackCompleted: () =>
                          _log.add('onPlaybackCompleted'),
                      onError: (error) => _log.add('onError: $error'),
                    ),
                  ),
                  if (!_isFullscreen)
                    Positioned(
                      top: 12,
                      left: 12,
                      child: IgnorePointer(
                        child: ValueListenableBuilder<String?>(
                          valueListenable: _adLeft,
                          builder: (context, left, _) => left == null
                              ? const SizedBox.shrink()
                              : _AdChip(left),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!_isFullscreen) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: Text(
                  'Timed metadata is data the stream carries on its own '
                  'timeline — ID3 tags, EXT-X-DATERANGE — and '
                  'onTimedMetadata hands each cue to your app as playback '
                  'reaches it: the callback an SSAI tracking SDK plugs into.',
                  style: TextStyle(color: InkColors.description, fontSize: 12),
                ),
              ),
              const Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 6, 16, 2),
                  child: Text(
                    'CUES & SIMULATED BEACONS · NEWEST FIRST',
                    style: TextStyle(
                      color: InkColors.groupHeader,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: ValueListenableBuilder<List<_CueRow>>(
                  valueListenable: _rows,
                  builder: (context, rows, _) => _CueList(rows),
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

/// "Ad break · 0:10", counting down.
class _AdChip extends StatelessWidget {
  const _AdChip(this.left);

  final String left;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: InkColors.accent,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'Ad break · $left',
        style: const TextStyle(
          color: Colors.black,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _CueList extends StatelessWidget {
  const _CueList(this.rows);

  final List<_CueRow> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      decoration: BoxDecoration(
        color: InkColors.rowSurface,
        border: Border.all(color: InkColors.rowBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: rows.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Cues show up here as the playhead reaches them, the first '
                'at 0:02.',
                style: TextStyle(color: InkColors.description, fontSize: 12),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: rows.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, color: InkColors.rowBorder),
              itemBuilder: (context, index) => _CueTile(rows[index]),
            ),
    );
  }
}

/// One row: position · type · key fields (wrapping) · duration.
class _CueTile extends StatelessWidget {
  const _CueTile(this.row);

  final _CueRow row;

  @override
  Widget build(BuildContext context) {
    final accent = row.kind != _RowKind.cue;
    final durationMs = row.durationMs;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            child: Text(
              _clock(row.atMs),
              style: const TextStyle(
                color: Color(0x99FFFFFF),
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
          SizedBox(
            width: 82,
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: accent ? const Color(0x24F6C445) : InkColors.tagBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  row.type,
                  style: TextStyle(
                    color: accent ? InkColors.accent : const Color(0xCCFFFFFF),
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  for (final (i, (key, value)) in row.parts.indexed) ...[
                    if (i > 0) const TextSpan(text: ' · '),
                    if (key.isNotEmpty)
                      TextSpan(
                        text: '$key ',
                        style: const TextStyle(color: InkColors.description),
                      ),
                    TextSpan(text: value),
                  ],
                ],
              ),
              style: TextStyle(
                color: row.kind == _RowKind.beacon
                    ? InkColors.accent
                    : InkColors.title,
                fontSize: 12,
              ),
            ),
          ),
          if (durationMs != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                '${(durationMs / 1000).toStringAsFixed(1)} s',
                style: const TextStyle(
                  color: InkColors.description,
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
