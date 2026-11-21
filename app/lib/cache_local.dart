// v1.5.1 · Caché local de los datos del Excel en un ARCHIVO propio de la app.
//
// Hasta v1.5.0 la caché (~1,36 MB) vivía dentro de SharedPreferences. En Android eso obliga a
// leer y procesar todo ese texto al abrir la app (antes de la primera pantalla) y a reescribirlo
// entero cada vez que se guarda cualquier ajuste. Ahora:
//   · los datos van en un archivo independiente (escritura atómica: temporal + renombrar);
//   · se leen y procesan en un isolate (fuera del hilo de la interfaz);
//   · la caché antigua se migra una sola vez, sin perder datos, y solo se borra de
//     SharedPreferences después de comprobar que el archivo quedó bien escrito.
//
// La caché es solo una COPIA de lectura: nunca se usa para liberar ni para decidir pendientes
// como «confirmados». Lo que se muestre desde aquí se rotula «sin confirmar».
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Clave de la caché antigua (v1.0–v1.5.0) en SharedPreferences.
const clavePrefsAntigua = 'cache_data';

/// Hora (UTC, ISO-8601) de la última vez que el servidor confirmó los datos guardados.
const claveConfirmado = 'cache_confirmado';

/// Límite de seguridad: no se guarda una caché mayor (mismo criterio que v1.5.0).
const limiteCache = 4 * 1024 * 1024;

/// Resultado de leer la caché: datos crudos (para consultas incrementales) y ya procesados.
class CacheLeida {
  final Map<String, dynamic> raw;
  final SheetData data;
  const CacheLeida(this.raw, this.data);
}

/// Lo que se ejecuta en el isolate: decodificar el JSON y construir las solicitudes.
CacheLeida decodificarCache(String txt) {
  final raw = Map<String, dynamic>.from(jsonDecode(txt) as Map);
  return CacheLeida(raw, SheetData.fromJson(raw));
}

/// Construye SheetData en un isolate a partir de un mapa ya decodificado.
SheetData _construir(Map<String, dynamic> raw) => SheetData.fromJson(raw);

/// Filas a partir de las cuales conviene construir los datos fuera del hilo principal.
const umbralIsolate = 300;

/// Construye los datos sin bloquear la interfaz cuando el volumen lo justifica.
Future<SheetData> construirDatos(Map<String, dynamic> raw) {
  final n = (raw['filas'] as List?)?.length ?? 0;
  return n >= umbralIsolate ? compute(_construir, raw) : Future.value(SheetData.fromJson(raw));
}

class CacheLocal {
  CacheLocal({Future<Directory> Function()? directorio}) : _directorio = directorio ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directorio;
  static const nombreArchivo = 'cache_datos_v1.json';

  Future<File> _archivo() async => File('${(await _directorio()).path}/$nombreArchivo');

  /// Migra la caché antigua de SharedPreferences al archivo (una sola vez).
  /// Devuelve true si migró. Si algo falla, la caché antigua se conserva intacta.
  Future<bool> migrarSiHaceFalta(SharedPreferences p) async {
    final antigua = p.getString(clavePrefsAntigua);
    if (antigua == null) return false;
    try {
      final f = await _archivo();
      if (!await f.exists()) {
        // Solo se migra un JSON válido (una caché corrupta se descarta, como en v1.5.0).
        jsonDecode(antigua);
        await _escribir(f, antigua);
        if (await f.readAsString() != antigua) return false; // verificación: no se borra nada
      }
      await p.remove(clavePrefsAntigua);
      return true;
    } on FormatException {
      await p.remove(clavePrefsAntigua); // caché antigua corrupta: v1.5.0 también la ignoraba
      return false;
    } catch (_) {
      return false; // se reintenta en el próximo arranque
    }
  }

  /// Lee y procesa la caché en un isolate. null si no hay caché o está dañada.
  Future<CacheLeida?> leer() async {
    try {
      final f = await _archivo();
      if (!await f.exists()) return null;
      final txt = await f.readAsString();
      if (txt.isEmpty) return null;
      return await compute(decodificarCache, txt);
    } catch (_) {
      return null; // caché dañada: se ignora y se descarga de nuevo
    }
  }

  /// Guarda los datos (JSON en un isolate + escritura atómica). La caché es opcional: nunca falla.
  Future<void> guardar(Map<String, dynamic> raw) async {
    try {
      final txt = await compute(jsonEncode, raw);
      if (txt.length >= limiteCache) return;
      await _escribir(await _archivo(), txt);
    } catch (_) {/* la caché es opcional */}
  }

  /// Escritura atómica: si la app se cierra a mitad, queda el archivo anterior completo.
  Future<void> _escribir(File f, String txt) async {
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(txt, flush: true);
    await tmp.rename(f.path);
  }

  Future<void> borrar() async {
    try {
      final f = await _archivo();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
