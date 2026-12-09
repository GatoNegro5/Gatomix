import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/fiesta_dance.dart';
import '../providers/theme_provider.dart';
import '../providers/vibe_hub_provider.dart';

/// 3.2.47 Revisar Fiesta: motivo legible de cada pista.
const Map<FiestaWhy, String> kFiestaWhyLabels = <FiestaWhy, String>{
  FiestaWhy.marked: 'Marcada ✓ (siempre entra)',
  FiestaWhy.top: 'Bailable',
  FiestaWhy.filled: 'Completa el género',
  FiestaWhy.unmeasured: 'Sin analizar todavía (aún no entra)',
  FiestaWhy.low: 'No se baila (bajo 70 %)',
  FiestaWhy.floor: 'Floja de energía',
  FiestaWhy.banned: 'Marcada ✗ (nunca entra)',
};

const String kFiestaReviewTitle = 'Revisar Fiesta';

String fiestaReviewName(String path) {
  final String n = path.split(RegExp(r'[\\/]')).last;
  final int dot = n.lastIndexOf('.');
  return dot > 0 ? n.substring(0, dot) : n;
}

Future<void> showFiestaReviewDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const FiestaReviewDialog(),
);

/// 3.2.47: dialogo Revisar Fiesta: por genero, puntaje bailable, si suena
/// y marcas ✓ (siempre) / ✗ (nunca). Las marcas van al espejo; la cola y
/// el candado no se tocan (se aplican al cerrar, sin cortar la pista).
class FiestaReviewDialog extends ConsumerStatefulWidget {
  const FiestaReviewDialog({super.key});

  @override
  ConsumerState<FiestaReviewDialog> createState() => _FiestaReviewDialogState();
}

class _FiestaReviewDialogState extends ConsumerState<FiestaReviewDialog> {
  List<FiestaReviewRow>? _rows;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<FiestaReviewRow> r = await ref
        .read(vibeHubProvider.notifier)
        .fiestaReview();
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _mark(FiestaReviewRow row, FiestaMark m) async {
    await ref
        .read(vibeHubProvider.notifier)
        .setFiestaMark(row.path, row.mark == m ? null : m);
    _changed = true;
    await _load();
  }

  void _close() {
    if (_changed) ref.read(vibeHubProvider.notifier).refreshFiesta();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final List<FiestaReviewRow>? rows = _rows;
    final List<Object> items = <Object>[];
    if (rows != null) {
      String? sub;
      for (final FiestaReviewRow r in rows) {
        if (r.sub != sub) {
          sub = r.sub;
          items.add(sub);
        }
        items.add(r);
      }
    }
    return AlertDialog(
      key: const Key('fiesta-review-dialog'),
      backgroundColor: GatoMixTheme.bgPanel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      title: const Text(
        kFiestaReviewTitle,
        style: TextStyle(color: GatoMixTheme.fire, fontSize: 16),
      ),
      content: SizedBox(
        width: math.min(560, size.width - 48),
        height: math.min(520, size.height * 0.65),
        child: rows == null
            ? const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : rows.isEmpty
            ? const Center(
                child: Text(
                  'Pon a sonar una estación para revisar su Fiesta.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Text(
                    '✓ siempre entra · ✗ nunca entra · el resto lo decide '
                    'el puntaje bailable (0-100) y el piso de energía.',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (BuildContext c, int i) {
                        final Object it = items[i];
                        if (it is String) return _header(it, rows);
                        return _row(it as FiestaReviewRow, i);
                      },
                    ),
                  ),
                ],
              ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('fiesta-review-close'),
          onPressed: _close,
          child: const Text('Listo'),
        ),
      ],
    );
  }

  Widget _header(String sub, List<FiestaReviewRow> rows) {
    int n = 0;
    int on = 0;
    for (final FiestaReviewRow r in rows) {
      if (r.sub != sub) continue;
      n++;
      if (r.plays) on++;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Text(
        '$sub · suenan $on de $n',
        key: Key('fiesta-review-sub-$sub'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: GatoMixTheme.fire,
          fontWeight: FontWeight.bold,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _row(FiestaReviewRow r, int i) {
    final double? sc = r.score;
    final String why = r.why == null ? '' : ' · ${kFiestaWhyLabels[r.why]!}';
    return Row(
      key: Key('fiesta-review-row-$i'),
      children: <Widget>[
        Icon(
          r.plays ? Icons.celebration : Icons.block,
          size: 14,
          color: r.plays ? GatoMixTheme.fire : Colors.white24,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                fiestaReviewName(r.path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: r.plays ? Colors.white : Colors.white54,
                  fontSize: 12,
                ),
              ),
              Text(
                '${sc == null ? 'Sin puntaje' : 'Bailable ${sc.round()}'}$why',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
          ),
        ),
        _markButton(
          key: Key('fiesta-mark-always-$i'),
          on: r.mark == FiestaMark.always,
          icon: Icons.check,
          color: GatoMixTheme.syncActive,
          tip: 'Siempre en Fiesta',
          onTap: () => _mark(r, FiestaMark.always),
        ),
        _markButton(
          key: Key('fiesta-mark-never-$i'),
          on: r.mark == FiestaMark.never,
          icon: Icons.close,
          color: Colors.redAccent,
          tip: 'Nunca en Fiesta (Automix no cambia)',
          onTap: () => _mark(r, FiestaMark.never),
        ),
      ],
    );
  }

  Widget _markButton({
    required Key key,
    required bool on,
    required IconData icon,
    required Color color,
    required String tip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tip,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? color.withValues(alpha: 0.2) : Colors.transparent,
            border: Border.all(color: on ? color : Colors.white24),
          ),
          child: Icon(icon, size: 15, color: on ? color : Colors.white38),
        ),
      ),
    );
  }
}

/// 3.2.47: acceso a Revisar Fiesta en el Hub (solo con Fiesta encendida).
class FiestaReviewHubButton extends StatelessWidget {
  const FiestaReviewHubButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('hub-fiesta-review'),
        onPressed: () => showFiestaReviewDialog(context),
        icon: const Icon(
          Icons.fact_check_outlined,
          size: 15,
          color: GatoMixTheme.fire,
        ),
        label: const Text(
          kFiestaReviewTitle,
          style: TextStyle(color: GatoMixTheme.fire, fontSize: 12),
        ),
      ),
    );
  }
}
