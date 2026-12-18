import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:muses/utils/audio_format_utils.dart';
import 'package:muses/utils/audio_quality_badge_policy.dart';
import 'package:muses/widgets/audio_quality_badges.dart';
import 'package:muses/widgets/lossless_mark.dart';

/// Format and quality for the immersive timeline.
class ImmersiveFormatBadge extends StatelessWidget {
  const ImmersiveFormatBadge({
    super.key,
    required this.metadata,
    required this.quality,
    required this.style,
  });

  final Map<String, dynamic>? metadata;
  final String quality;
  final TextStyle style;

  static String? _format(Object? value) {
    final raw = value?.toString().trim().toLowerCase();
    if (raw == null || raw.isEmpty || raw == 'unknown') return null;
    // Ogg is also used for Vorbis. Never infer Opus from the container.
    return switch (raw) {
      'ogg' || 'oga' => 'ogg',
      'vorbis' || 'ogg vorbis' => 'vorbis',
      'wavpack' => 'wv',
      'musepack' => 'mpc',
      _ => normalizeAudioFormatValue(raw) ?? raw,
    };
  }

  @override
  Widget build(BuildContext context) {
    final format = _format(metadata?['format']);
    final codec = _format(metadata?['audio_codec']);
    final kind = switch (codec) {
      'aac' ||
      'alac' ||
      'flac' ||
      'opus' ||
      'vorbis' ||
      'mp3' ||
      'eac3' ||
      'ac3' ||
      'ac4' => codec,
      _ => format ?? codec,
    };
    final lossless =
        quality == simpleQualityLossless || quality == simpleQualityHiRes;
    final name = switch (kind) {
      'wv' => 'WavPack',
      'vorbis' => 'Vorbis',
      'eac3' => 'E-AC-3',
      'ac3' => 'AC-3',
      'ac4' => 'AC-4',
      null => quality,
      _ => kind.toUpperCase(),
    };
    final label = switch (kind) {
      'eac3' || 'ac3' || 'ac4' => '$simpleQualityDolby $name',
      null => quality,
      _ => lossless ? '$name $quality' : name,
    };
    final color = style.color ?? Colors.white;
    final mark = switch (kind) {
      'ac3' || 'eac3' || 'ac4' => CustomPaint(
        size: const Size(16, 10),
        painter: DolbyLogoPainter(color: color),
      ),
      'alac' => LosslessMark(size: 11, color: color),
      null when lossless => LosslessMark(size: 11, color: color),
      _ => CustomPaint(
        size: const Size(18, 12),
        painter: _FormatMark(kind, color),
      ),
    };
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            mark,
            const SizedBox(width: 3),
            Text(label, style: style.copyWith(fontSize: 14)),
          ],
        ),
      ),
    );
  }
}

/// Monochrome Muses symbols drawn on an 18 by 12 grid at timeline size.
class _FormatMark extends CustomPainter {
  const _FormatMark(this.kind, this.color);
  final String? kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = color;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.5;
    void bars(List<double> heights) {
      final step = size.width / heights.length;
      for (var i = 0; i < heights.length; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset((i + .5) * step, 6),
              width: step * .64,
              height: heights[i],
            ),
            const Radius.circular(1),
          ),
          ink,
        );
      }
    }

    switch (kind) {
      case 'flac':
        bars(const [3, 6, 10, 12, 8, 5, 3]);
      case 'aac':
        for (final radius in [3.0, 7.0, 11.0]) {
          canvas.drawArc(
            Rect.fromCircle(center: const Offset(3, 6), radius: radius),
            -.47,
            .94,
            false,
            stroke..strokeWidth = 2,
          );
        }
        canvas.drawCircle(const Offset(3, 6), 1.2, ink);
      case 'opus':
        canvas.drawCircle(const Offset(9, 6), 5.25, stroke);
        canvas.drawPath(
          Path()
            ..moveTo(1, 6)
            ..cubicTo(5, 6, 6, 1, 9, 6)
            ..cubicTo(12, 11, 13, 6, 17, 6),
          stroke,
        );
      case 'ogg' || 'vorbis':
        canvas.drawPath(
          Path()
            ..moveTo(1, 6)
            ..quadraticBezierTo(7, -2, 13, 6)
            ..quadraticBezierTo(7, 14, 1, 6)
            ..close()
            ..moveTo(13, 6)
            ..lineTo(17, 2)
            ..lineTo(17, 10)
            ..close(),
          ink,
        );
      case 'wav':
        canvas.drawPath(
          Path()
            ..moveTo(1, 6)
            ..cubicTo(4, -10, 6, 22, 9, 6)
            ..cubicTo(12, -10, 14, 22, 17, 6),
          stroke,
        );
      case 'aiff':
        canvas.drawPath(
          Path()
            ..moveTo(1, 6)
            ..lineTo(4, 6)
            ..lineTo(7, 1)
            ..lineTo(10, 11)
            ..lineTo(13, 3)
            ..lineTo(15, 6)
            ..lineTo(17, 6),
          stroke,
        );
      case 'm4a' || 'm4b' || 'mov':
        canvas.drawPath(
          Path()
            ..moveTo(6, 9)
            ..lineTo(6, 2.5)
            ..lineTo(15, 1)
            ..lineTo(15, 7.5),
          stroke,
        );
        for (final center in const [Offset(4, 9.5), Offset(13, 8)]) {
          canvas.drawOval(
            Rect.fromCenter(center: center, width: 5.5, height: 4),
            ink,
          );
        }
      case 'dsf' || 'dff' || 'dsd':
        for (var i = 0; i < 8; i++) {
          canvas.drawCircle(
            Offset(2 + i * 2, 6 - 4 * math.sin(i * math.pi / 3.5)),
            1.15,
            ink,
          );
        }
      case 'wv':
        canvas.drawPath(
          Path()
            ..moveTo(1, 2)
            ..lineTo(5, 10)
            ..lineTo(9, 2)
            ..lineTo(13, 10)
            ..lineTo(17, 2),
          stroke..strokeWidth = 2,
        );
      case 'ape':
        for (final center in const [
          Offset(3, 5),
          Offset(7, 2),
          Offset(11, 2),
          Offset(15, 5),
        ]) {
          canvas.drawCircle(center, 1.7, ink);
        }
        canvas.drawOval(const Rect.fromLTWH(5, 5, 8, 7), ink);
      case 'mpc':
        bars(const [10, 5, 9, 5, 10]);
      case 'wma':
        for (final x in [2.0, 7.0, 12.0]) {
          canvas.drawLine(
            Offset(x, 10),
            Offset(x + 4, 2),
            stroke..strokeWidth = 2.5,
          );
        }
      default:
        bars(const [4, 9, 12, 6, 9, 4]);
    }
  }

  @override
  bool shouldRepaint(_FormatMark oldDelegate) =>
      kind != oldDelegate.kind || color != oldDelegate.color;
}
