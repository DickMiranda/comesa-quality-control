// v1.5.1 · Tiempos de arranque MEDIDOS en este celular (Diagnóstico). Solo lectura.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../arranque.dart';
import '../theme.dart';

String _ms(int? v) => v == null ? '—' : '$v ms';

String textoResultado(String r) => switch (r) {
      'confirmado' => 'datos confirmados',
      'confirmado_completo' => 'confirmados (descarga completa)',
      'sin_conexion' => 'sin conexión',
      'error' => 'error del servidor',
      _ => r,
    };

class TiemposArranque extends StatelessWidget {
  const TiemposArranque({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<SharedPreferences>(
      future: SharedPreferences.getInstance(),
      builder: (context, snap) {
        final regs = snap.hasData ? leerRegistros(snap.data!) : const <RegistroArranque>[];
        return Card(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const ListTile(
              title: Text('TIEMPOS DE ARRANQUE (MEDIDOS EN ESTE CELULAR)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
              subtitle: Text('Desde que inicia la app (sin contar el arranque de Android). Últimos 15 registros.',
                  style: TextStyle(fontSize: 12)),
            ),
            if (regs.isEmpty) const ListTile(dense: true, title: Text('Aún no hay mediciones.')),
            for (final r in regs)
              ListTile(
                dense: true,
                leading: Icon(r.tipo == 'frio' ? Icons.power_settings_new : Icons.flip_to_front,
                    color: r.resultado.startsWith('confirmado') ? verdeComesa : ambar),
                title: Text(r.tipo == 'frio'
                    ? 'Arranque · pantalla ${_ms(r.primeraPantallaMs)} · caché ${_ms(r.cacheMs)}${r.conCache ? '' : ' (sin datos guardados)'}'
                        '${r.resumenMs == null ? '' : ' · pendientes ${_ms(r.resumenMs)}'}'
                    : 'Desde segundo plano'),
                subtitle: Text('${r.fecha.replaceFirst('T', ' ')} · ${textoResultado(r.resultado)}'
                    '${r.confirmadoMs == null ? '' : ' en ${r.confirmadoMs} ms'}'),
              ),
          ]),
        );
      },
    );
  }
}
