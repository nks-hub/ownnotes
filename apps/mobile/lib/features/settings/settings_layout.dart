import 'package:flutter/material.dart';

class SettingsColumn extends StatelessWidget {
  const SettingsColumn({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: child,
      ),
    ),
  );
}

class SettingsSection extends StatelessWidget {
  const SettingsSection(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.tertiary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class FontSizeControl extends StatelessWidget {
  const FontSizeControl({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final slider = Semantics(
      label: label,
      child: Slider(
        min: 12,
        max: 28,
        divisions: 8,
        value: value,
        label: '${value.round()}',
        semanticFormatterCallback: (v) => '${v.round()}',
        onChanged: onChanged,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final inline =
            constraints.maxWidth >=
            480 * MediaQuery.textScalerOf(context).scale(16) / 16;
        final heading = ListTile(
          leading: const Icon(Icons.format_size_outlined),
          title: Text(label),
          trailing: Text('${value.round()}'),
        );
        if (inline) {
          return Row(
            children: [
              Expanded(child: heading),
              Expanded(child: slider),
            ],
          );
        }
        return Column(children: [heading, slider]);
      },
    );
  }
}
