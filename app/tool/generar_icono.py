#!/usr/bin/env python3
"""v1.9.0 · Genera el ícono de COMESA QC (diseño original; NO usa el logotipo oficial de COMESA).

Motivo: tuerca hexagonal de acero (metalmecánica / fundición) con «QC» y un sello verde de liberación (✓),
sobre azul industrial. Produce todos los formatos de Android:
  · tool/icons/mipmap-*/ic_launcher.png y ic_launcher_round.png (íconos clásicos, 48 dp)
  · tool/icons_adaptativo/mipmap-*/ic_launcher_foreground.png y ic_launcher_monochrome.png (108 dp, Android 8+ / 13+)
  · tool/icons_adaptativo/mipmap-anydpi-v26/ic_launcher.xml y ic_launcher_round.xml
  · tool/icons_adaptativo/values/ic_launcher_background.xml
  · tool/icono_play_512.png (tienda / documentación)
Uso: python3 tool/generar_icono.py   (requiere: pip install cairocffi)
"""
import math
import os

import cairocffi as cairo

AQUI = os.path.dirname(os.path.abspath(__file__))
AZUL_1, AZUL_2 = (0x0B / 255, 0x25 / 255, 0x45 / 255), (0x1B / 255, 0x45 / 255, 0x7A / 255)
VERDE = (0x2E / 255, 0x9E / 255, 0x5B / 255)
DENS = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}


def hexagono(ctx, cx, cy, r, giro=0.0):
    for i in range(6):
        a = math.radians(60 * i + giro)
        x, y = cx + r * math.cos(a), cy + r * math.sin(a)
        ctx.move_to(x, y) if i == 0 else ctx.line_to(x, y)
    ctx.close_path()


def fondo(ctx, s, redondeado):
    g = cairo.LinearGradient(0, 0, s, s)
    g.add_color_stop_rgb(0, *AZUL_2)
    g.add_color_stop_rgb(1, *AZUL_1)
    if redondeado == 'circulo':
        ctx.arc(s / 2, s / 2, s / 2, 0, 2 * math.pi)
    elif redondeado:
        r = s * 0.2
        ctx.new_sub_path()
        for cx, cy, a0 in ((s - r, r, -90), (s - r, s - r, 0), (r, s - r, 90), (r, r, 180)):
            ctx.arc(cx, cy, r, math.radians(a0), math.radians(a0 + 90))
        ctx.close_path()
    else:
        ctx.rectangle(0, 0, s, s)
    ctx.set_source(g)
    ctx.fill()


def motivo(ctx, mono=False):
    """Dibuja el motivo en un lienzo de 108 × 108 unidades (zona segura: círculo de radio 33 en 54,54)."""
    cx, cy = 52.0, 52.0
    # Tuerca hexagonal de acero
    hexagono(ctx, cx, cy, 28.5, 0)
    if mono:
        ctx.set_source_rgb(1, 1, 1)
    else:
        g = cairo.LinearGradient(cx - 28, cy - 28, cx + 28, cy + 28)
        g.add_color_stop_rgb(0, 0.93, 0.95, 0.97)
        g.add_color_stop_rgb(0.55, 0.74, 0.79, 0.85)
        g.add_color_stop_rgb(1, 0.55, 0.61, 0.69)
        ctx.set_source(g)
    ctx.fill()
    # Bisel interior
    if not mono:
        hexagono(ctx, cx, cy, 24.5, 0)
        ctx.set_source_rgba(1, 1, 1, 0.35)
        ctx.set_line_width(1.2)
        ctx.stroke()
    # Agujero roscado (azul) con «QC»
    ctx.arc(cx, cy, 17.0, 0, 2 * math.pi)
    if mono:
        ctx.set_operator(cairo.OPERATOR_CLEAR)
        ctx.fill()
        ctx.set_operator(cairo.OPERATOR_OVER)
    else:
        ctx.set_source_rgb(*AZUL_1)
        ctx.fill()
        ctx.arc(cx, cy, 17.0, 0, 2 * math.pi)
        ctx.set_source_rgba(0, 0, 0, 0.25)
        ctx.set_line_width(1.0)
        ctx.stroke()
    ctx.select_font_face('Inter', cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
    ctx.set_font_size(15.5)
    xb, yb, ancho, alto, _, _ = ctx.text_extents('QC')
    ctx.move_to(cx - ancho / 2 - xb, cy - alto / 2 - yb)
    if mono:
        ctx.set_operator(cairo.OPERATOR_OVER)
        ctx.set_source_rgb(1, 1, 1)
    else:
        ctx.set_source_rgb(1, 1, 1)
    ctx.show_text('QC')
    # Sello verde de liberación con ✓
    bx, by, br = 72.0, 72.0, 11.5
    ctx.arc(bx, by, br + 2.2, 0, 2 * math.pi)
    if mono:
        ctx.set_operator(cairo.OPERATOR_CLEAR)
        ctx.fill()
        ctx.set_operator(cairo.OPERATOR_OVER)
        ctx.arc(bx, by, br, 0, 2 * math.pi)
        ctx.set_source_rgb(1, 1, 1)
        ctx.fill()
    else:
        ctx.set_source_rgb(*AZUL_1)
        ctx.fill()
        ctx.arc(bx, by, br, 0, 2 * math.pi)
        ctx.set_source_rgb(*VERDE)
        ctx.fill()
    ctx.move_to(bx - 5.6, by + 0.4)
    ctx.line_to(bx - 1.6, by + 4.4)
    ctx.line_to(bx + 6.0, by - 4.4)
    ctx.set_line_width(3.0)
    ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    if mono:
        ctx.set_operator(cairo.OPERATOR_CLEAR)
        ctx.stroke()
        ctx.set_operator(cairo.OPERATOR_OVER)
    else:
        ctx.set_source_rgb(1, 1, 1)
        ctx.stroke()


def superficie(px):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, px, px)
    ctx = cairo.Context(s)
    ctx.set_antialias(cairo.ANTIALIAS_BEST)
    return s, ctx


def clasico(px, forma):
    """Ícono clásico (48 dp): fondo + motivo ampliado (sin recorte adaptativo)."""
    s, ctx = superficie(px)
    fondo(ctx, px, forma)
    ctx.save()
    escala = px / 108 * 1.28           # el motivo ocupa ~85 % del ícono
    ctx.translate(px / 2, px / 2)
    ctx.scale(escala, escala)
    ctx.translate(-54, -54)
    motivo(ctx)
    ctx.restore()
    return s


def capa(px, mono=False):
    s, ctx = superficie(px)
    ctx.scale(px / 108, px / 108)
    motivo(ctx, mono=mono)
    return s


def guardar(s, ruta):
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    s.write_to_png(ruta)


def main():
    for d, f in DENS.items():
        guardar(clasico(round(48 * f), True), os.path.join(AQUI, 'icons', f'mipmap-{d}', 'ic_launcher.png'))
        guardar(clasico(round(48 * f), 'circulo'), os.path.join(AQUI, 'icons', f'mipmap-{d}', 'ic_launcher_round.png'))
        guardar(capa(round(108 * f)), os.path.join(AQUI, 'icons_adaptativo', f'mipmap-{d}', 'ic_launcher_foreground.png'))
        guardar(capa(round(108 * f), mono=True), os.path.join(AQUI, 'icons_adaptativo', f'mipmap-{d}', 'ic_launcher_monochrome.png'))
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
           '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
           '    <background android:drawable="@color/ic_launcher_background"/>\n'
           '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
           '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>\n'
           '</adaptive-icon>\n')
    for n in ('ic_launcher.xml', 'ic_launcher_round.xml'):
        ruta = os.path.join(AQUI, 'icons_adaptativo', 'mipmap-anydpi-v26', n)
        os.makedirs(os.path.dirname(ruta), exist_ok=True)
        open(ruta, 'w', encoding='utf-8').write(xml)
    ruta = os.path.join(AQUI, 'icons_adaptativo', 'values', 'ic_launcher_background.xml')
    os.makedirs(os.path.dirname(ruta), exist_ok=True)
    open(ruta, 'w', encoding='utf-8').write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
                                            '    <color name="ic_launcher_background">#123764</color>\n</resources>\n')
    guardar(clasico(512, False), os.path.join(AQUI, 'icono_play_512.png'))
    print('íconos generados')


if __name__ == '__main__':
    main()
