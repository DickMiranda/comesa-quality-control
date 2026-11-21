import 'package:flutter/material.dart';

import '../main.dart';
import '../state.dart';
import '../sync.dart';
import '../theme.dart';

String horaCorta(DateTime d) => '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';

/// Texto y color del estado de conexión (sin errores rojos por cortes momentáneos).
(IconData, Color, String) descripcionEstado(AppState a) {
  final s = a.sync;
  final ult = s.ultimaOk == null ? null : horaCorta(s.ultimaOk!);
  if (s.estado == EstadoConexion.error) return (Icons.error_outline, rojo, 'Requiere atención');
  if (s.sincronizando && s.estado != EstadoConexion.sinConexion) {
    return (Icons.sync, Colors.lightBlueAccent, ult == null ? 'Conectando…' : 'Sincronizando · $ult');
  }
  if (s.estado == EstadoConexion.enLinea) return (Icons.cloud_done, verdeComesa, 'En línea · $ult');
  if (s.estado == EstadoConexion.sinConexion) {
    final seg = s.proximoIntento == null ? null : s.proximoIntento!.difference(DateTime.now()).inSeconds;
    final reintento = seg == null ? '' : ' · reintento en ${seg < 1 ? 1 : seg} s';
    return (Icons.cloud_off, ambar, ult == null ? 'Sin conexión$reintento' : 'Sin conexión · datos de $ult$reintento');
  }
  return (Icons.cloud_queue, Colors.white70, a.desdeCache ? 'Datos guardados · conectando…' : 'Conectando…');
}

/// Píldora de estado para cabeceras oscuras (Inicio).
class EstadoSyncChip extends StatelessWidget {
  final bool claro;
  const EstadoSyncChip({super.key, this.claro = true});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final (icono, color, texto) = descripcionEstado(appState);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: (claro ? Colors.white : color).withOpacity(.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withOpacity(.6)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icono, size: 15, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(texto,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: claro ? Colors.white : null)),
            ),
          ]),
        );
      },
    );
  }
}

/// Botón de sincronización: gira mientras actualiza y no permite pulsaciones repetidas.
class BotonSync extends StatefulWidget {
  const BotonSync({super.key});
  @override
  State<BotonSync> createState() => _BotonSyncState();
}

class _BotonSyncState extends State<BotonSync> with SingleTickerProviderStateMixin {
  late final AnimationController _giro = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    appState.addListener(_alCambiar);
    if (appState.loading) _giro.repeat();
  }

  void _alCambiar() {
    if (!mounted) return;
    _actualizarGiro();
    setState(() {});
  }

  /// La animación se controla fuera de build() (evita reconstrucciones durante el build).
  void _actualizarGiro() {
    final ocupado = appState.loading;
    if (ocupado && !_giro.isAnimating) {
      _giro.repeat();
    } else if (!ocupado && _giro.isAnimating) {
      _giro.stop();
      _giro.animateTo(1, duration: Duration(milliseconds: (1100 * (1 - _giro.value)).round())).then((_) {
        if (mounted) _giro.value = 0;
      });
    }
  }

  @override
  void dispose() {
    appState.removeListener(_alCambiar);
    _giro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ocupado = appState.loading;
    return IconButton(
      tooltip: ocupado ? 'Sincronizando…' : 'Sincronizar ahora',
      onPressed: ocupado ? null : () => appState.refresh(),
      icon: RotationTransition(turns: _giro, child: const Icon(Icons.sync)),
    );
  }
}

/// Aviso discreto (ámbar) de conexión interrumpida, o error crítico (rojo) que requiere intervención.
class AvisoConexion extends StatelessWidget {
  const AvisoConexion({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final s = appState.sync;
        if (s.estado == EstadoConexion.error && s.errorCritico != null) {
          return _barra(Icons.error_outline, rojo, 'Problema con el servidor: ${s.errorCritico}');
        }
        if (s.estado == EstadoConexion.sinConexion && appState.prefs.avisoErroresSync) {
          final (_, color, texto) = descripcionEstado(appState);
          return _barra(Icons.wifi_off, color, '$texto. Se muestran los últimos datos válidos.');
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _barra(IconData i, Color c, String t) => Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: c.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(i, color: c, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: const TextStyle(fontSize: 12.5))),
        ]),
      );
}
