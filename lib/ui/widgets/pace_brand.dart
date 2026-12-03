/// PACE logo from the logo kit (design/logo/kit/GUIDELINES.md):
/// white versions on dark backgrounds, horizontal at least 96 px wide.
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class PaceLogo extends StatelessWidget {
  /// Horizontal lockup, the primary version.
  const PaceLogo({super.key, this.width = 200})
    : asset = 'assets/logo/pace-horizontal-white.svg',
      aspectRatio = 730 / 256;

  /// Symbol only, for tight spaces such as loading.
  const PaceLogo.symbol({super.key, this.width = 96})
    : asset = 'assets/logo/pace-symbol-white.svg',
      aspectRatio = 1;

  final String asset;
  final double width;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    asset,
    width: width,
    height: width / aspectRatio,
    semanticsLabel: 'PACE',
  );
}
