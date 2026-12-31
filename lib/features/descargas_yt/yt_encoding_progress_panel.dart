// #23A (YT-DOWNLOAD-UX): panel de progreso de Descargas YT (solo Flutter).
import 'package:flutter/material.dart';

/// Etapas visibles del flujo de descarga.
const String kYtStageDownloading = 'Descargando...';
const String kYtStageEncoding = 'Codificando a MP3...';
const String kYtStagePost = 'Quitando silencios, BPM y −14 LUFS...';
const String kYtStageCancelling = 'Cancelando...';

class YtEncodingProgressPanel extends StatelessWidget {
  const YtEncodingProgressPanel({
    super.key,
    required this.stage,
    required this.elapsedLabel,
    this.etaLabel,
    this.progress,
    this.onCancel,
    this.cancelling = false,
  });

  /// Etapa actual.
  final String stage;

  /// Cronometro en vivo, mm:ss.
  final String elapsedLabel;

  /// ETA aproximada, mm:ss, o null si no se puede estimar.
  final String? etaLabel;

  /// Avance 0..1; null = barra indeterminada.
  final double? progress;

  final VoidCallback? onCancel;
  final bool cancelling;

  @override
  Widget build(BuildContext context) {
    final double? p = progress?.clamp(0.0, 1.0).toDouble();
    final String eta = etaLabel == null ? '' : ' · ETA aprox. $etaLabel';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        key: const Key('yt-progress-panel'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              key: const Key('yt-progress-bar'),
              value: p,
              minHeight: 6,
              backgroundColor: Colors.white10,
              color: const Color(0xFF00FFFF),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: <Widget>[
              Text(
                stage,
                key: const Key('yt-progress-stage'),
                style: const TextStyle(
                  color: Color(0xFF39FF14),
                  fontFamily: 'Consolas',
                  fontSize: 13,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                'Tiempo $elapsedLabel$eta${p == null ? '' : ' · ${(p * 100).floor()}%'}',
                key: const Key('yt-progress-time'),
                style: const TextStyle(
                  color: Colors.white70,
                  fontFamily: 'Consolas',
                  fontSize: 12,
                ),
              ),
              OutlinedButton.icon(
                key: const Key('yt-progress-cancel'),
                onPressed: cancelling ? null : onCancel,
                icon: const Icon(Icons.close, size: 16),
                label: Text(cancelling ? 'Cancelando...' : 'Cancelar'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.redAccent,
                  side: const BorderSide(color: Colors.redAccent),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
