import 'package:flutter/material.dart';

const appName = 'DecentraDonate';

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.25),
        child: Image.asset(
          'assets/brand/logo.png',
          width: size,
          height: size,
          excludeFromSemantics: true,
        ),
      );
}

class BrandMascot extends StatefulWidget {
  const BrandMascot({super.key});

  @override
  State<BrandMascot> createState() => _BrandMascotState();
}

class _BrandMascotState extends State<BrandMascot> {
  int replay = 0;

  @override
  Widget build(BuildContext context) {
    final mascot = Image.asset(
      'assets/brand/mascot.png',
      width: 126,
      height: 126,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    );
    if (MediaQuery.disableAnimationsOf(context)) return mascot;

    return IconButton(
      tooltip: 'Putar animasi maskot',
      onPressed: () => setState(() => replay++),
      icon: TweenAnimationBuilder<double>(
        key: ValueKey(replay),
        tween: Tween(begin: 0.86, end: 1),
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) => Transform.scale(
          scale: scale,
          child: child,
        ),
        child: mascot,
      ),
    );
  }
}
