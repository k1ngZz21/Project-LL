import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import 'skeleton.dart';
import '../core/localization/app_language.dart';

class LearnLiteLoadingIndicator extends StatelessWidget {
  const LearnLiteLoadingIndicator({this.label = 'Loading', super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: context.tr(label),
      value: context.tr('In progress'),
      child: const Center(
        child: SizedBox.square(
          dimension: 30,
          child: CircularProgressIndicator(
            color: AppColors.primary,
            strokeWidth: 3,
            strokeCap: StrokeCap.round,
          ),
        ),
      ),
    );
  }
}

/// A section placeholder, sized like the content so the layout does not
/// jump when data arrives. It is a skeleton card (see `skeleton.dart`): it
/// stays invisible for fast local reads and shimmers only for slower ones.
class LoadingCard extends StatelessWidget {
  const LoadingCard({this.height = 120, this.leading = false, super.key});

  final double height;
  final bool leading;

  @override
  Widget build(BuildContext context) => Skeleton(
    child: SkeletonCard(height: height, leading: leading),
  );
}
