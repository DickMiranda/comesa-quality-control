// Pruebas v1.3.0 del motor de sincronización (reloj simulado con fake_async, sin red real).
import 'dart:async';
import 'dart:io' show SocketException;

import 'package:comesa_qc/api.dart' show ApiException;
import 'package:comesa_qc/constantes.dart';
import 'package:comesa_qc/models.dart';
import 'package:comesa_qc/sync.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> fila(int n, String est, {String? id}) =>
    {'fila': n, 'k': id ?? 'f$n', 'id': id, 'v': {'ESTADO': est}, 'd': '2026-11-20 16:35:00', 'b': false};

Map<String, dynamic> completa(String ver, List<Map<String, dynamic>> filas) =>
    {'ok': true, 'completo': true, 'datosVersion': ver, 'backend': '1.3.0', 'modo': 'PRODUCCION', 'filas': filas};

/// Backend simulado: registra cada consulta y responde según la cola o el modo actual.
class FalsoBackend {
  final bases = <String?>[];
  int enVuelo = 0, maxEnVuelo = 0;
  Object? fallar;
  Duration demora = const Duration(milliseconds: 200);
  String ver = 'v1';

  Future<Map<String, dynamic>> consultar(String? base) async {
    bases.add(base);
    enVuelo++;
    if (enVuelo > maxEnVuelo) maxEnVuelo = enVuelo;
    try {
      await Future<void>.delayed(demora);
      if (fallar != null) throw fallar!;
      if (base == ver) return {'ok': true, 'sinCambios': true, 'datosVersion': ver, 'base': base};
      return completa(ver, [fila(10, 'PENDIENTE', id: 'a'), fila(11, 'PENDIENTE')]);
    } finally {
      enVuelo--;
    }
  }
}

void main() {
  group('Excel oficial', () {
    test('enlace exacto del Spreadsheet original (no respaldos)', () {
      expect(kExcelOficialUrl,
          'https://docs.google.com/spreadsheets/d/1vMPySaCKDNzZVLfpTunzAKmS3QiBFLE9EK0Ux7mWea0/edit');
      expect(kAppVersion, '1.3.0');
    });
  });

  group('SyncEngine', () {
    late FalsoBackend be;
    late SyncEngine s;
    var aplicados = 0, conCambios = 0, cancelados = 0;

    setUp(() {
      be = FalsoBackend();
      aplicados = conCambios = cancelados = 0;
    });

    SyncEngine crear(FakeAsync fa) {
      final inicio = DateTime(2026, 11, 20, 16, 40);
      return SyncEngine(
        consultar: be.consultar,
        alAplicar: (_, c) {
          aplicados++;
          if (c) conCambios++;
        },
        cancelar: () => cancelados++,
        reloj: () => inicio.add(fa.elapsed),
      );
    }

    test('cada 60 s mientras está visible; incremental tras la primera', () {
      fakeAsync((fa) {
        s = crear(fa)..iniciar();
        fa.elapse(const Duration(seconds: 1));
        expect(be.bases, [null]);
        expect(s.estado, EstadoConexion.enLinea);
        fa.elapse(const Duration(seconds: 59));
        expect(be.bases.length, 1, reason: 'no antes de 60 s');
        fa.elapse(const Duration(seconds: 2));
        expect(be.bases, [null, 'v1']);
        fa.elapse(const Duration(minutes: 5));
        expect(be.bases.length, 7);
        expect(be.bases.skip(1).every((b) => b == 'v1'), isTrue, reason: 'consultas incrementales');
        expect(conCambios, 1, reason: 'sinCambios no reconstruye la lista');
        s.detener();
      });
    });

    test('en segundo plano no consulta; al volver sincroniza de inmediato', () {
      fakeAsync((fa) {
        s = crear(fa)..iniciar();
        fa.elapse(const Duration(seconds: 1));
        s.setVisible(false);
        fa.elapse(const Duration(hours: 2));
        expect(be.bases.length, 1, reason: 'cero consultas en segundo plano');
        expect(s.proximoIntento, isNull);
        s.setVisible(true);
        fa.elapse(const Duration(milliseconds: 300));
        expect(be.bases.length, 2, reason: 'sincronización inmediata al volver');
        s.detener();
      });
    });

    test('pasar a segundo plano cancela la consulta en curso sin marcar error', () {
      fakeAsync((fa) {
        be.demora = const Duration(seconds: 10);
        s = crear(fa)..iniciar();
        fa.elapse(const Duration(seconds: 1));
        s.setVisible(false);
        expect(cancelados, 1);
        fa.elapse(const Duration(seconds: 20));
        expect(s.errorCritico, isNull);
        expect(s.estado, isNot(EstadoConexion.error));
        s.detener();
      });
    });

    test('nunca dos consultas simultáneas (botón + temporizador + reanudar)', () {
      fakeAsync((fa) {
        be.demora = const Duration(seconds: 3);
        s = crear(fa)..iniciar();
        for (var i = 0; i < 5; i++) {
          unawaited(s.sincronizar());
        }
        s.setVisible(false);
        s.setVisible(true);
        fa.elapse(const Duration(seconds: 1));
        unawaited(s.sincronizar());
        fa.elapse(const Duration(minutes: 3));
        expect(be.maxEnVuelo, 1);
        s.detener();
      });
    });

    test('sin Internet: espera progresiva 5→10→20…≤300 s y conserva los datos', () {
      fakeAsync((fa) {
        s = crear(fa)..iniciar();
        fa.elapse(const Duration(seconds: 1));
        final antes = s.raw;
        final ultimaOk = s.ultimaOk;
        be.fallar = const SocketException('sin red');
        fa.elapse(const Duration(seconds: 60));
        expect(s.estado, EstadoConexion.sinConexion);
        expect(s.errorCritico, isNull, reason: 'desconexión momentánea no es error rojo');
        expect(s.raw, same(antes), reason: 'últimos datos válidos visibles');
        expect(s.ultimaOk, ultimaOk);
        final n0 = be.bases.length;
        fa.elapse(const Duration(seconds: 6));
        expect(be.bases.length, n0 + 1, reason: '1.er reintento a 5 s');
        fa.elapse(const Duration(seconds: 10));
        expect(be.bases.length, n0 + 2, reason: '2.º a 10 s');
        fa.elapse(const Duration(hours: 1));
        // 5+10+20+40+80+160 = 315 s y luego cada 300 s → ~17 intentos en 1 h, no 720.
        expect(be.bases.length - n0, lessThan(20));
        expect(s.esperaPara(1), const Duration(seconds: 5));
        expect(s.esperaPara(2), const Duration(seconds: 10));
        expect(s.esperaPara(20), const Duration(minutes: 5));
        be.fallar = null;
        fa.elapse(const Duration(minutes: 6));
        expect(s.estado, EstadoConexion.enLinea);
        expect(s.fallos, 0);
        s.detener();
      });
    });

    test('problema real (clave inválida) sí se informa como error', () {
      fakeAsync((fa) {
        be.fallar = ApiException('CLAVE_INVALIDA', 'Clave de aplicación inválida');
        s = crear(fa)..iniciar();
        fa.elapse(const Duration(seconds: 1));
        expect(s.estado, EstadoConexion.error);
        expect(s.errorCritico, 'Clave de aplicación inválida');
        s.detener();
      });
    });

    test('clasificación de fallos', () {
      expect(clasificarFallo(TimeoutException('t'), visible: true), TipoFallo.transitorio);
      expect(clasificarFallo(ApiException('HTTP_503', 'x'), visible: true), TipoFallo.transitorio);
      expect(clasificarFallo(ApiException('HTTP_403', 'x'), visible: true), TipoFallo.critico);
      expect(clasificarFallo(ApiException('NO_INSTALADO', 'x'), visible: true), TipoFallo.critico);
      expect(clasificarFallo(const SocketException('x'), visible: false), TipoFallo.cancelado);
    });
  });

  group('aplicarRespuesta (incremental)', () {
    final base = completa('v1', [fila(10, 'PENDIENTE', id: 'a'), fila(11, 'PENDIENTE'), fila(12, 'PENDIENTE')]);

    test('sinCambios conserva filas', () {
      final (r, c) = aplicarRespuesta(base, {'ok': true, 'sinCambios': true, 'datosVersion': 'v1'});
      expect(c, isFalse);
      expect((r['filas'] as List).length, 3);
    });

    test('delta: modifica, agrega, elimina y ordena por fila', () {
      final (r, c) = aplicarRespuesta(base, {
        'ok': true, 'base': 'v1', 'datosVersion': 'v2',
        'cambios': [fila(11, 'LIBERADO'), fila(5, 'PENDIENTE', id: 'n')],
        'eliminados': ['a'],
      });
      expect(c, isTrue);
      final filas = (r['filas'] as List).cast<Map>();
      expect(filas.map((f) => f['fila']), [5, 11, 12]);
      expect(filas[1]['v']['ESTADO'], 'LIBERADO');
      expect(r['datosVersion'], 'v2');
    });

    test('delta de otra versión → se fuerza consulta completa', () {
      final (r, c) = aplicarRespuesta(base, {'ok': true, 'base': 'v0', 'datosVersion': 'v9', 'cambios': []});
      expect(c, isFalse);
      expect(r['datosVersion'], isNull);
      expect((r['filas'] as List).length, 3, reason: 'no se pierden datos');
    });

    test('respuesta completa reemplaza todo', () {
      final (r, c) = aplicarRespuesta(base, completa('v3', [fila(20, 'PENDIENTE')]));
      expect(c, isTrue);
      expect((r['filas'] as List).length, 1);
    });
  });

  group('Tiempos de la solicitud', () {
    test('diferencia Excel (A/B) vs detección', () {
      expect(retrasoDeteccion('20/11/2026', '16:00', '2026-11-20 16:35:10'), 35);
      expect(retrasoDeteccion('20/11', '9:05', '2026-11-20 09:05:00'), 0);
      expect(retrasoDeteccion('', '', '2026-11-20 09:05:00'), isNull);
      expect(textoRetraso(35), '35 min');
      expect(textoRetraso(null), contains('No calculable'));
    });
  });
}
