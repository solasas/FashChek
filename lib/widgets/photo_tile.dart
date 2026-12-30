import 'dart:typed_data';

import 'package:flutter/material.dart';

/// A photo the user has picked, or an invitation to pick one.
class PhotoTile extends StatelessWidget {
  const PhotoTile({
    super.key,
    required this.label,
    required this.icon,
    required this.photo,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Uint8List? photo;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final photo = this.photo;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: Material(
            color: colors.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: photo == null
                  ? BorderSide(color: colors.outlineVariant)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              button: true,
              label: photo == null ? 'Add $label' : 'Change $label',
              excludeSemantics: true,
              onTap: onTap,
              child: InkWell(
                onTap: onTap,
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : photo == null
                    ? _invitation(theme)
                    : Ink.image(
                        image: MemoryImage(photo),
                        fit: BoxFit.contain,
                        child: _changeBadge(colors),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: theme.textTheme.labelLarge),
      ],
    );
  }

  Widget _invitation(ThemeData theme) => Padding(
    padding: const EdgeInsets.all(12),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        children: [
          Icon(icon, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 8),
          Text(
            'Tap to add',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );

  Widget? _changeBadge(ColorScheme colors) => onTap == null
      ? null
      : Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: CircleAvatar(
              radius: 16,
              backgroundColor: colors.secondaryContainer,
              foregroundColor: colors.onSecondaryContainer,
              child: const Icon(Icons.edit_outlined, size: 18),
            ),
          ),
        );
}
