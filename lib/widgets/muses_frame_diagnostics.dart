import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Opt-in profile instrumentation. It adds no render object or animation.
class MusesFrameDiagnostics extends StatefulWidget {
  const MusesFrameDiagnostics({super.key, required this.child});
  final Widget child;
  @override
  State<MusesFrameDiagnostics> createState() => _MusesFrameDiagnosticsState();
}

class _MusesFrameDiagnosticsState extends State<MusesFrameDiagnostics> {
  final _frames = <ui.FrameTiming>[];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addTimingsCallback(_collect);
  }

  void _collect(List<ui.FrameTiming> frames) {
    if (!mounted) return;
    _frames.addAll(frames);
    if (_frames.length < 60) return;
    final build = [
      for (final frame in _frames) frame.buildDuration.inMicroseconds,
    ]..sort();
    final raster = [
      for (final frame in _frames) frame.rasterDuration.inMicroseconds,
    ]..sort();
    final hz = View.of(context).display.refreshRate;
    final budget = 1000000 / (hz > 0 ? hz : 60);
    debugPrint(
      'MUSES_FRAME_METRICS ${jsonEncode({'frames': _frames.length, 'refreshHz': hz, 'buildP50Ms': build[build.length ~/ 2] / 1000, 'buildP95Ms': build[(build.length * .95).floor().clamp(0, build.length - 1)] / 1000, 'rasterP50Ms': raster[raster.length ~/ 2] / 1000, 'rasterP95Ms': raster[(raster.length * .95).floor().clamp(0, raster.length - 1)] / 1000, 'phaseOverBudget': _frames.where((frame) => frame.buildDuration.inMicroseconds > budget || frame.rasterDuration.inMicroseconds > budget).length, 'rssBytes': ProcessInfo.currentRss})}',
    );
    _frames.clear();
  }

  @override
  Widget build(BuildContext context) => widget.child;
  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(_collect);
    super.dispose();
  }
}
