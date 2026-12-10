import 'package:flutter/material.dart';
import 'brand.dart';

class BrandLoading extends StatefulWidget {
  const BrandLoading({super.key, this.label, this.size = 56});
  final String? label;
  final double size;

  @override
  State<BrandLoading> createState() => _BrandLoadingState();
}

class _BrandLoadingState extends State<BrandLoading>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      motion.stop();
      motion.value = 0;
    } else if (!motion.isAnimating) {
      motion.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        label: widget.label ?? 'Memuat',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: motion,
              builder: (_, child) => Transform.translate(
                offset: Offset(
                    0,
                    -widget.size *
                        .12 *
                        Curves.easeInOut.transform(motion.value)),
                child: child,
              ),
              child: Image.asset('assets/brand/mascot.png',
                  width: widget.size,
                  height: widget.size,
                  excludeFromSemantics: true),
            ),
            if (widget.label case final String label)
              ExcludeSemantics(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      );
}

class BrandProgress extends StatelessWidget {
  const BrandProgress({super.key, required this.value, required this.label});
  final double value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final progress = value.clamp(0.0, 1.0).toDouble();
    final hundredths = (progress * 10000).floor();
    final percent = progress > 0 && hundredths == 0
        ? '<0,01%'
        : hundredths % 100 == 0
            ? '${hundredths ~/ 100}%'
            : '${(hundredths / 100).toStringAsFixed(2).replaceAll('.', ',')}%';
    return Semantics(
      label: label,
      value: percent,
      child: ExcludeSemantics(
        child: Column(children: [
          Align(
            alignment: Alignment(progress * 2 - 1, 0),
            child: const BrandLoading(size: 32),
          ),
          SizedBox(
            width: double.infinity,
            height: 8,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ColoredBox(
                color: colors.surfaceContainerHighest,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: progress,
                    heightFactor: 1,
                    child: ColoredBox(color: colors.primary),
                  ),
                ),
              ),
            ),
          ),
          Text(percent),
        ]),
      ),
    );
  }
}

class BrandSplash extends StatelessWidget {
  const BrandSplash({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: BrandLoading(label: appName, size: 150)),
      );
}
