import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 自适应长度判定的单行智能滚动文本组件：
/// - 依据所在容器的真实可用宽度（`LayoutBuilder`）与渲染字体（合并 `DefaultTextStyle`）精确测宽；
/// - 未超出可用宽度时，静态正常显示，不滚动、不显示省略号；
/// - 超出可用宽度时，去掉 `...` 省略号，停顿阅读片刻后平滑横向循环滚动完整内容。
class AutoScrollText extends StatefulWidget {
  const AutoScrollText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
    this.velocity = 36.0,
    this.pauseDuration = const Duration(milliseconds: 1600),
    this.gap = 42.0,
    this.fadeOverflowEdges = true,
  });

  final String text;
  final TextStyle? style;
  final TextAlign textAlign;

  /// 横向滚动速度（逻辑像素/秒）
  final double velocity;

  /// 每次回到开头后停留阅读的时间
  final Duration pauseDuration;

  /// 循环衔接时首尾之间的留白宽度
  final double gap;

  /// 超出时是否对溢出边缘做柔和渐隐
  final bool fadeOverflowEdges;

  @override
  State<AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<AutoScrollText> {
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _pauseTimer;
  int _cycleToken = 0;
  String? _activeSignature;

  @override
  void dispose() {
    _cycleToken++;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _stopMarquee() {
    _cycleToken++;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _activeSignature = null;
    if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollCtrl.hasClients && _activeSignature == null) {
          _scrollCtrl.jumpTo(0);
        }
      });
    }
  }

  void _ensureMarquee({
    required String signature,
    required double distance,
  }) {
    if (_activeSignature == signature) return;
    _activeSignature = signature;
    final token = ++_cycleToken;
    _pauseTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _cycleToken) return;
      if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0) {
        _scrollCtrl.jumpTo(0);
      }
      _scheduleCycle(token, distance);
    });
  }

  void _scheduleCycle(int token, double distance) {
    if (!mounted || token != _cycleToken) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    _pauseTimer?.cancel();
    _pauseTimer = Timer(widget.pauseDuration, () async {
      if (!mounted || token != _cycleToken || !_scrollCtrl.hasClients) return;
      final maxExtent = _scrollCtrl.position.maxScrollExtent;
      if (maxExtent <= 0.5) return;
      final target = math.min(distance, maxExtent);
      final millis =
          ((target / widget.velocity) * 1000).round().clamp(800, 30000);
      try {
        await _scrollCtrl.animateTo(
          target,
          duration: Duration(milliseconds: millis),
          curve: Curves.linear,
        );
      } catch (_) {
        return;
      }
      if (!mounted || token != _cycleToken || !_scrollCtrl.hasClients) return;
      _scrollCtrl.jumpTo(0);
      _scheduleCycle(token, distance);
    });
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth ||
            constraints.maxWidth <= 0 ||
            widget.text.isEmpty) {
          _stopMarquee();
          return Text(
            widget.text,
            style: widget.style,
            textAlign: widget.textAlign,
            maxLines: 1,
            softWrap: false,
          );
        }

        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: effectiveStyle),
          maxLines: 1,
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        final textWidth = painter.width;
        painter.dispose();

        // 留 1px 浮点测量容差，未超出容器真实宽度时不滚动、直接完整静态显示
        if (textWidth <= constraints.maxWidth + 1.0) {
          _stopMarquee();
          final child = Text(
            widget.text,
            style: widget.style,
            textAlign: widget.textAlign,
            maxLines: 1,
            softWrap: false,
          );
          if (widget.textAlign == TextAlign.start && !constraints.hasTightWidth) {
            return child;
          }
          return SizedBox(width: constraints.maxWidth, child: child);
        }

        final distance = textWidth + widget.gap;
        final signature =
            '${widget.text}|${constraints.maxWidth.round()}|${textWidth.round()}|${effectiveStyle.fontSize}';
        _ensureMarquee(signature: signature, distance: distance);

        final scrollable = SingleChildScrollView(
          controller: _scrollCtrl,
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.text,
                style: widget.style,
                maxLines: 1,
                softWrap: false,
              ),
              SizedBox(width: widget.gap),
              Text(
                widget.text,
                style: widget.style,
                maxLines: 1,
                softWrap: false,
              ),
            ],
          ),
        );

        if (!widget.fadeOverflowEdges) {
          return SizedBox(
            width: constraints.maxWidth,
            child: scrollable,
          );
        }

        return SizedBox(
          width: constraints.maxWidth,
          child: AnimatedBuilder(
            animation: _scrollCtrl,
            builder: (context, child) {
              final atStart =
                  !_scrollCtrl.hasClients || _scrollCtrl.offset <= 1.0;
              return ShaderMask(
                shaderCallback: (rect) => LinearGradient(
                  colors: atStart
                      ? const [Colors.white, Colors.white, Colors.transparent]
                      : const [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                  stops: atStart
                      ? const [0.0, 0.92, 1.0]
                      : const [0.0, 0.05, 0.92, 1.0],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: child,
              );
            },
            child: scrollable,
          ),
        );
      },
    );
  }
}
