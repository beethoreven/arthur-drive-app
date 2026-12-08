import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../services/files.dart';
import '../widgets/common.dart';

/// 原生預覽：圖片、文字、PDF、播放音樂（MP3）。內容從服務讀回來，不經過瀏覽器。
class PreviewScreen extends StatefulWidget {
  const PreviewScreen({super.key, required this.space, required this.entry});
  final Space space;
  final Entry entry;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  final _cancel = CancelToken();
  Uint8List? _bytes;
  Object? _error;
  int _done = 0;
  int _total = -1;
  AudioPlayer? _player;
  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final _subscriptions = <StreamSubscription<Object?>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.of(context, listen: false);
    setState(() {
      _error = null;
      _bytes = null;
    });
    try {
      final bytes = await state.client.previewBytes(widget.space.id, widget.entry.path, cancel: _cancel, onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      });
      if (!mounted) return;
      final data = Uint8List.fromList(bytes);
      setState(() => _bytes = data);
      if (widget.entry.preview == PreviewKind.audio) await _startAudio(data);
    } on CancelledException {
      return;
    } on Object catch (e) {
      if (e is OfflineException) state.reportOffline(e);
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _startAudio(Uint8List data) async {
    // 播放器要檔案：寫進暫存區再播（BytesSource 不是每個平台都支援）。
    final file = await previewCacheFile('preview-${DateTime.now().millisecondsSinceEpoch}-${widget.entry.name}');
    await file.writeAsBytes(data, flush: true);
    final player = AudioPlayer();
    _player = player;
    _subscriptions
      ..add(player.onPlayerStateChanged.listen((s) => mounted ? setState(() => _playerState = s) : null))
      ..add(player.onPositionChanged.listen((p) => mounted ? setState(() => _position = p) : null))
      ..add(player.onDurationChanged.listen((d) => mounted ? setState(() => _duration = d) : null));
    await player.play(DeviceFileSource(file.path));
  }

  @override
  void dispose() {
    _cancel.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.entry.name, overflow: TextOverflow.ellipsis)),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(AppScope.of(context, listen: false).describe(_error!), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('重試')),
          ]),
        ),
      );
    }
    final bytes = _bytes;
    if (bytes == null) {
      final fraction = _total > 0 ? _done / _total : null;
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 200, child: LinearProgressIndicator(value: fraction)),
          const SizedBox(height: 12),
          Text(_total > 0 ? '${formatBytes(_done)} / ${formatBytes(_total)}' : '讀取中…'),
        ]),
      );
    }
    switch (widget.entry.preview) {
      case PreviewKind.image:
        return InteractiveViewer(
          maxScale: 8,
          child: Center(
            child: Image.memory(bytes, errorBuilder: (_, _, _) => const Text('這張圖片打不開')),
          ),
        );
      case PreviewKind.text:
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(utf8.decode(bytes, allowMalformed: true), style: const TextStyle(fontFamily: 'monospace')),
        );
      case PreviewKind.pdf:
        return PdfViewer.data(bytes, sourceName: widget.entry.path);
      case PreviewKind.audio:
        return _audio();
      default:
        return const Center(child: Text('這種檔案不能預覽，請下載'));
    }
  }

  Widget _audio() {
    final player = _player;
    final playing = _playerState == PlayerState.playing;
    final max = _duration.inMilliseconds > 0 ? _duration.inMilliseconds.toDouble() : 1.0;
    String fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.audiotrack, size: 96),
          const SizedBox(height: 16),
          Text(widget.entry.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          Slider(
            value: _position.inMilliseconds.clamp(0, max.toInt()).toDouble(),
            max: max,
            onChanged: player == null ? null : (v) => player.seek(Duration(milliseconds: v.toInt())),
          ),
          Text('${fmt(_position)} / ${fmt(_duration)}'),
          const SizedBox(height: 8),
          IconButton.filled(
            iconSize: 40,
            icon: Icon(playing ? Icons.pause : Icons.play_arrow),
            onPressed: player == null ? null : () => playing ? player.pause() : player.resume(),
          ),
        ]),
      ),
    );
  }
}
