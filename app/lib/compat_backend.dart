// v1.9.1 · COMPATIBILIDAD CON EL BACKEND (la comparten la app abierta y la tarea de Android).
//
// La cola solo puede reintentar sola una liberación sin respuesta si el backend reconoce el idOperacion (1.9.0+).
// Esa decisión NO puede depender de memoria de la app abierta: la tarea de WorkManager corre en otro «isolate» y
// debe llegar a la misma conclusión. Por eso la versión del backend y la diferencia de reloj se guardan en
// SharedPreferences y se refrescan con `ping` (acción de solo lectura, existe en 1.8.3 y 1.9.0) antes de cada pasada.
//
// Valor desconocido (nunca se vio el backend) = NO idempotente: es el lado seguro.
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart' show versionAlMenos;

const kClaveVersionBackend = 'qc_backend_version';
const kClaveOffsetReloj = 'qc_backend_offset_ms';

/// Primera versión del backend que reconoce el idOperacion del teléfono y responde «duplicado».
const kVersionIdempotente = '1.9.0';

bool versionIdempotente(String v) => v.trim().isNotEmpty && versionAlMenos(v.trim(), kVersionIdempotente);

Future<void> guardarVersionBackend(String version, {Duration? offsetReloj}) async {
  final v = version.trim();
  if (v.isEmpty) return;
  final p = await SharedPreferences.getInstance();
  await p.setString(kClaveVersionBackend, v);
  if (offsetReloj != null) await p.setInt(kClaveOffsetReloj, offsetReloj.inMilliseconds);
}

Future<String> leerVersionBackend() async {
  final p = await SharedPreferences.getInstance();
  await p.reload(); // la otra parte (app o tarea de Android) pudo escribir
  return p.getString(kClaveVersionBackend) ?? '';
}

Future<Duration?> leerOffsetReloj() async {
  final p = await SharedPreferences.getInstance();
  await p.reload();
  final ms = p.getInt(kClaveOffsetReloj);
  return ms == null ? null : Duration(milliseconds: ms);
}

Future<bool> backendIdempotenteGuardado() async => versionIdempotente(await leerVersionBackend());
