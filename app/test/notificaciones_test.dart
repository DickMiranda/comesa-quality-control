import 'dart:io';

import 'package:comesa_qc/notif_routing.dart';
import 'package:comesa_qc/push.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

// Payloads EXACTOS que envía el backend (Code.gs → revisarNuevasSolicitudes).
const individual = <String, dynamic>{
  'tipo': 'nueva',
  'id': '3f1c2a9e-7b1d-4c55-9a1e-0c9d7e6b5a41',
  'fila': '2725',
  'ot': '0597-2026',
  'codigo': '1106-114-R',
};
const agrupado = <String, dynamic>{
  'tipo': 'lote',
  'cantidad': '3',
  'ids': 'a1,b2,c3',
};

void main() {
  group('Aviso individual → detalle de la solicitud', () {
    void esDetalle(DestinoNotificacion d) {
      expect(d.tipo, TipoDestino.detalle);
      expect(d.id, individual['id']);
      expect(d.fila, 2725);
    }

    test('app en segundo plano (onMessageOpenedApp) y cerrada (getInitialMessage)', () {
      esDetalle(destinoDe(Map<String, dynamic>.from(individual)));
    });
    test('app abierta: notificación local → payload → toque', () {
      esDetalle(destinoDe(decodePayload(encodePayload(individual))));
    });
  });

  group('Aviso agrupado → lista de solicitudes nuevas', () {
    void esLista(DestinoNotificacion d) {
      expect(d.tipo, TipoDestino.listaNuevas);
      expect(d.ids, {'a1', 'b2', 'c3'});
    }

    test('segundo plano / cerrada', () => esLista(destinoDe(Map<String, dynamic>.from(agrupado))));
    test('app abierta (payload local)', () => esLista(destinoDe(decodePayload(encodePayload(agrupado)))));
    test('tipo lote prevalece aunque llegara un id', () {
      expect(destinoDe({...agrupado, 'id': 'x'}).tipo, TipoDestino.listaNuevas);
    });
    test('aviso sin id ni ids → lista de nuevas (24 h)', () {
      final d = destinoDe({'tipo': 'nueva'});
      expect(d.tipo, TipoDestino.listaNuevas);
      expect(d.ids, isEmpty);
    });
  });

  test('payload conserva caracteres especiales', () {
    final raro = {'ot': 'OT 1/2 & 3=4;ñ', 'codigo': 'A,B'};
    expect(decodePayload(encodePayload(raro)), raro);
  });

  test('anti-rebote: el mismo toque por dos vías abre una sola pantalla', () {
    final a = AntiRebote();
    final t = DateTime(2026, 11, 20, 10);
    expect(a.permitir(individual, ahora: t), isTrue);
    expect(a.permitir(Map<String, dynamic>.from(individual), ahora: t.add(const Duration(seconds: 1))), isFalse);
    expect(a.permitir(agrupado, ahora: t.add(const Duration(seconds: 2))), isTrue);
    expect(a.permitir(individual, ahora: t.add(const Duration(seconds: 30))), isTrue);
  });

  test('canal Android de alta prioridad coincide con el backend', () {
    expect(canal.id, 'nuevas_solicitudes');
    expect(canal.importance, Importance.high);
    final gs = File('../backend/Code.gs').readAsStringSync();
    expect(gs.contains("CANAL_ANDROID: 'nuevas_solicitudes'"), isTrue);
    expect(gs.contains("icon: 'ic_stat_comesa'"), isTrue);
    expect(gs.contains("topic: opts.topic || QC.TOPIC") && gs.contains("TOPIC: '$topicNuevas'"), isTrue);
    // v1.4.0: temas y canales adicionales idénticos en app y backend
    expect(gs.contains("topic: '$topicRecordatorios', canal: '${canalRecordatorios.id}'"), isTrue);
    expect(gs.contains("topic: '$topicAlertas', canal: '${canalAlertas.id}'"), isTrue);
    expect(gs.contains("channel_id: opts.canal || QC.CANAL_ANDROID"), isTrue);
  });
}
