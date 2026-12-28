import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/battery_progress_painter.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:flutter/material.dart';

/// Keeps animation local to the track so the surrounding dock stays still.
class BatteryProgressTrack extends StatefulWidget {
  const BatteryProgressTrack({
    super.key,
    this.paintKey,
    required this.style,
    required this.palette,
    required this.status,
    required this.progress,
    this.animateProgress = false,
  });

  final Key? paintKey;
  final BatteryProgressStyle style;
  final AppPalette palette;
  final BatteryProgressStatus status;
  final double progress;
  final bool animateProgress;

  @override
  State<BatteryProgressTrack> createState() => _BatteryProgressTrackState();
}

class _BatteryProgressTrackState extends State<BatteryProgressTrack>
    with TickerProviderStateMixin {
  late final _chargeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  late final _completionController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  bool _motionAllowed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant BatteryProgressTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
    if (_motionAllowed &&
        widget.style != BatteryProgressStyle.classic &&
        widget.status == BatteryProgressStatus.completed &&
        oldWidget.status != BatteryProgressStatus.completed) {
      _completionController.forward(from: 0);
    }
  }

  void _syncMotion() {
    final charging =
        _motionAllowed && widget.status == BatteryProgressStatus.running;
    if (charging && !_chargeController.isAnimating) {
      _chargeController.repeat();
    } else if (!charging && _chargeController.isAnimating) {
      _chargeController.stop();
    }

    if ((_completionController.isAnimating ||
            _completionController.value != 0) &&
        (!_motionAllowed ||
            widget.status != BatteryProgressStatus.completed ||
            widget.style == BatteryProgressStyle.classic)) {
      _completionController.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final classic = widget.style == BatteryProgressStyle.classic;
    final charging =
        _motionAllowed && widget.status == BatteryProgressStatus.running;
    Widget paintTrack(double progress, Widget? child) => CustomPaint(
      key: widget.paintKey,
      painter: BatteryProgressPainter(
        style: widget.style,
        palette: widget.palette,
        status: widget.status,
        progress: progress,
        charge: charging ? _chargeController : null,
        completion: _motionAllowed && !classic ? _completionController : null,
      ),
      child: child,
    );

    final trackSize = SizedBox(
      width: double.infinity,
      height: classic ? 13 : 20,
    );
    return RepaintBoundary(
      child: charging && widget.animateProgress
          ? TweenAnimationBuilder<double>(
              tween: Tween(end: widget.progress),
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              builder: (context, progress, child) =>
                  paintTrack(progress, child),
              child: trackSize,
            )
          : paintTrack(widget.progress, trackSize),
    );
  }

  @override
  void dispose() {
    _chargeController.dispose();
    _completionController.dispose();
    super.dispose();
  }
}
