import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/fiesta_pro/fiesta_pro_core.dart' show FiestaCabinFx;
import 'package:gatomix/core/fiesta_pro/fiesta_pro_summary.dart';

import '../../../shared/ui/dj_desktop_screen.dart';
import '../../../shared/ui/dj_phone_screen.dart'
    show DjPhoneActions, DjPhoneModel;

/// DIF-86 / #13B: pantalla de escritorio del modo Fiesta (Windows y macOS).
/// Vive en la carpeta del modo; la base visual comun esta en dj/shared.
class FiestaDesktopView extends ConsumerWidget {
  const FiestaDesktopView({
    super.key,
    required this.model,
    required this.actions,
    required this.slots,
    required this.accent,
  });

  final DjPhoneModel model;
  final DjPhoneActions actions;
  final DjDesktopSlots slots;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final FiestaProActiveSummary? summary = ref.watch(fiestaProSummaryProvider);
    final Widget screen = DjDesktopScreen(
      prefix: 'fiesta',
      accent: accent,
      model: model,
      actions: actions,
      slots: slots,
    );
    if (summary == null) return screen;
    final FiestaCabinFx? fx = summary.suggestedFx;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          key: const Key('fiesta-pro-summary-desktop'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          color: Colors.black26,
          child: Row(
            children: <Widget>[
              Icon(Icons.local_fire_department, size: 15, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Set ${summary.blockName} · ${summary.progressLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (fx != null)
                Container(
                  key: const Key('fiesta-pro-fx-chip-desktop'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    'FX: ${FiestaProActiveSummary.fxLabel(fx)}',
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: screen),
      ],
    );
  }
}
