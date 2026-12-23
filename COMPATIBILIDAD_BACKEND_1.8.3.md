# COMESA QC · Compatibilidad de la app 1.9.x con el backend 1.8.3

Estado: v1.9.1 (estabilización previa a la integración de v1.9.0). Se describe qué hace la app cuando una liberación **no obtiene respuesta** y el backend puede ser 1.8.3 (producción actual) o 1.9.0.

## Regla

| Backend | ¿Reconoce el `idOperacion` del teléfono? | Sin respuesta del servidor |
|---|---|---|
| 1.9.0+ | Sí (responde «duplicado») | Reintento automático con espera creciente. Seguro. |
| 1.8.3 o versión desconocida | No (usa su propio UUID) | **No se reenvía.** Queda `PENDIENTE DE CONFIRMACIÓN` y se concilia con el HISTORIAL del servidor. |

La app guarda la versión del backend en `SharedPreferences` (`qc_backend_version`) y la refresca con `ping` antes de cada pasada de la cola. **La app abierta y la tarea de Android (WorkManager) usan la misma fábrica** (`crearColaLiberaciones`), de modo que aplican exactamente la misma protección. Valor desconocido = no idempotente (lado seguro).

## Conciliación (`app/lib/conciliacion.dart`)

Lee el HISTORIAL (acción de solo lectura que existe en 1.8.3 y 1.9.0) y busca la operación:

1. Si el DETALLE contiene `Operación <idOperacion>` (1.9.0) → es esa operación.
2. Si no (1.8.3): misma solicitud, inspector, fecha, hora y cantidades; registrada **después** del primer envío (reloj del servidor corregido con `ping`); y **no reclamada** por otra operación de la cola.
3. Veredictos: `escrita` → CONFIRMADA; `interrumpida` (EN_CURSO / ESCRITURA_PARCIAL / INCOMPLETA_DETECTADA) → INTERRUMPIDA; `noEscrita` (FALLIDA_SIN_ESCRITURA, o sin fila pasados **7 min** desde el último envío) → recién entonces se reenvía; `indeterminada` → sigue pendiente de confirmación.

Una reserva «ENVIANDO» vencida (teléfono apagado a mitad del envío) se trata igual que un envío sin respuesta.

## Garantías de la interfaz

* «No registrada» solo aparece con un rechazo **definitivo** del servidor (o la conciliación lo confirma tras una duda). Nunca mientras no se sepa si escribió.
* **No se puede descartar** una operación en cola, enviándose, pendiente de confirmación ni interrumpida. Solo una rechazada de forma definitiva. Una interrumpida se cierra únicamente después de completarla desde el formulario.
* Las fotografías se conservan hasta que la operación se resuelve; pasan a la cola de evidencias solo al confirmarse.
* El formulario de recuperación de una operación interrumpida parte de la nota (OBS) y cantidades originales, de modo que la nota se escribe al completarla.

## Cómo se comprobó (y qué no)

* **Ejecutado** — `backend/test/run_contrato.sh <datos.json> [Code.gs]`: contrato contra el `Code.gs` **real** de 1.8.3 y 1.9.0 (24 comprobaciones cada uno): el HISTORIAL trae los campos que usa la conciliación, 1.8.3 no guarda el ID del teléfono, dos liberaciones con iguales totales dan dos filas, un reenvío a ciegas duplica en 1.8.3 y no en 1.9.0, la escritura parcial es visible y recuperable. La réplica en JavaScript de las reglas que usa ese script es **solo de apoyo; no es una prueba de Flutter**.
* **Escrito, NO ejecutado donde se redactó** — `app/test/v191_test.dart` (código Dart real de la app contra un servidor simulado con las reglas de 1.8.3/1.9.0). Se ejecuta con `flutter test` en CI (`pruebas-app.yml`). Hasta que CI lo ejecute, no debe darse por aprobado.
