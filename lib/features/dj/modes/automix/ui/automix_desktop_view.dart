import 'package:flutter/material.dart';

import '../../../shared/ui/dj_desktop_screen.dart';
import '../../../shared/ui/dj_phone_screen.dart'
    show DjPhoneActions, DjPhoneModel;

/// DIF-86: pantalla de escritorio del modo Automix (Windows y macOS). Vive en la
/// carpeta del modo; la base visual comun esta en dj/shared.
class AutomixDesktopView extends StatelessWidget {
  const AutomixDesktopView({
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
  Widget build(BuildContext context) => DjDesktopScreen(
    prefix: 'automix',
    accent: accent,
    model: model,
    actions: actions,
    slots: slots,
  );
}
