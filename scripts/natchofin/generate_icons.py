#!/usr/bin/env python3
"""Génère l'icône Natchofin pour toutes les plateformes.

Icône dérivée du logo Jellyfin (CC BY-SA 4.0) : triangle arrondi en dégradé
violet vers bleu, N blanc au centre, fond sombre.

Usage : python3 -I scripts/natchofin/generate_icons.py (depuis la racine du dépôt).
Dépendances : rsvg-convert (brew install librsvg), Pillow.
Chaque PNG existant est régénéré à ses dimensions actuelles. Les icônes
alternatives Supporter héritées de Natchofin ne sont pas touchées.
"""

from __future__ import annotations

import io
import json
import subprocess
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
BG = "#101018"
GRAD = ('<linearGradient id="g" x1="0" y1="1" x2="1" y2="0">'
        '<stop offset="0" stop-color="#AA5CC3"/><stop offset="1" stop-color="#00A4DC"/></linearGradient>')
TRIANGLE = 'M0,-300 L300,230 L-300,230 Z'
LETTER = 'M-95,150 L-95,-40 L95,150 L95,-40'
MARK_H = 620.0  # hauteur du triangle, trait compris, en unités de la marque
MARK_W = 720.0  # largeur du triangle, trait et arrondis compris


def mark(color: bool = True) -> str:
    """La marque centrée sur (0, 0), hauteur ~MARK_H."""
    if color:
        return (f'<g transform="translate(0 35)"><path d="{TRIANGLE}" fill="url(#g)" stroke="url(#g)" '
                'stroke-width="90" stroke-linejoin="round"/>'
                f'<path d="{LETTER}" fill="none" stroke="#FFFFFF" stroke-width="56" '
                'stroke-linecap="round" stroke-linejoin="round"/></g>')
    return ('<defs><mask id="m" maskUnits="userSpaceOnUse" x="-2000" y="-2000" width="4000" height="4000">'
            '<rect x="-2000" y="-2000" width="4000" height="4000" fill="#fff"/>'
            f'<path d="{LETTER}" fill="none" stroke="#000" stroke-width="56" stroke-linecap="round" '
            'stroke-linejoin="round"/></mask></defs>'
            f'<g transform="translate(0 35)"><path mask="url(#m)" d="{TRIANGLE}" fill="#000" stroke="#000" '
            'stroke-width="90" stroke-linejoin="round"/></g>')


def scene(w: int, h: int, *, bg: bool, mark_frac: float, color: bool = True,
          text: bool = False) -> str:
    """SVG w×h. mark_frac : hauteur de la marque rapportée à min(w, h)."""
    s = mark_frac * min(w, h) / MARK_H
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">',
             f'<defs>{GRAD}</defs>']
    if bg:
        parts.append(f'<rect width="{w}" height="{h}" fill="{BG}"/>')
    if text:
        size = h * 0.21
        total = MARK_W * s + size * 0.45 + size * 4.6
        x0 = (w - total) / 2
        parts.append(f'<g transform="translate({x0 + MARK_W * s / 2:.1f} {h / 2:.1f}) scale({s:.4f})">{mark(color)}</g>')
        parts.append(f'<text x="{x0 + MARK_W * s + size * 0.45:.1f}" y="{h / 2 + size * 0.35:.1f}" '
                     'font-family="Helvetica Neue, Helvetica, Arial, sans-serif" font-weight="700" '
                     f'font-size="{size:.1f}" fill="#FFFFFF">Natchofin</text>')
    else:
        parts.append(f'<g transform="translate({w / 2:.1f} {h / 2:.1f}) scale({s:.4f})">{mark(color)}</g>')
    parts.append('</svg>')
    return ''.join(parts)


def render(svg: str, out: Path, w: int, h: int) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    png = subprocess.run(['rsvg-convert', '-w', str(w), '-h', str(h), '-f', 'png'],
                         input=svg.encode(), capture_output=True, check=True).stdout
    img = Image.open(io.BytesIO(png))
    fmt = {'.webp': 'WEBP', '.png': 'PNG'}[out.suffix]
    img.save(out, fmt)


def size_of(p: Path) -> tuple[int, int]:
    with Image.open(p) as im:
        return im.size


def main() -> int:
    done: list[str] = []

    def put(rel: str, svg_fn, w: int | None = None, h: int | None = None) -> None:
        p = ROOT / rel
        if w is None:
            w, h = size_of(p)
        render(svg_fn(w, h), p, w, h)
        done.append(rel)

    full = lambda w, h: scene(w, h, bg=True, mark_frac=0.62)
    fg = lambda w, h: scene(w, h, bg=False, mark_frac=0.50)
    mono = lambda w, h: scene(w, h, bg=False, mark_frac=0.50, color=False)
    banner = lambda w, h: scene(w, h, bg=True, mark_frac=0.5, text=True)
    back = lambda w, h: f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}"><rect width="{w}" height="{h}" fill="{BG}"/></svg>'
    empty = lambda w, h: f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}"/>'
    front = lambda w, h: scene(w, h, bg=False, mark_frac=0.62)

    # Sources lisibles, versionnées.
    src = ROOT / 'assets/natchofin'
    src.mkdir(parents=True, exist_ok=True)
    (src / 'icon.svg').write_text(full(1024, 1024))
    (src / 'foreground.svg').write_text(fg(1024, 1024))
    (src / 'monochrome.svg').write_text(mono(1024, 1024))
    (src / 'tv_banner.svg').write_text(banner(1600, 900))

    # Flutter (même noms de fichiers que Natchofin pour ne pas toucher au code).
    put('assets/natchofin.png', full)
    (ROOT / 'assets/natchofin.svg').write_text(full(1024, 1024))
    (ROOT / 'assets/natchofin_adaptive_foreground.svg').write_text(fg(1024, 1024))

    # Android : icône classique, calques adaptatifs, bannière TV.
    res = ROOT / 'android/app/src/main/res'
    for d, k in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}.items():
        if (res / f'mipmap-{d}/ic_launcher.png').exists():
            put(f'android/app/src/main/res/mipmap-{d}/ic_launcher.png', full)
        n = int(108 * k)
        put(f'android/app/src/main/res/drawable-{d}/ic_launcher_foreground.png', fg, n, n)
        put(f'android/app/src/main/res/drawable-{d}/ic_launcher_monochrome.png', mono, n, n)
        if (res / f'drawable-{d}/tv_banner.png').exists():
            put(f'android/app/src/main/res/drawable-{d}/tv_banner.png', banner)
    for xml in ('drawable/ic_launcher_foreground.xml', 'drawable/ic_launcher_monochrome.xml'):
        (res / xml).unlink(missing_ok=True)
    colors = res / 'values/colors.xml'
    txt = colors.read_text()
    import re
    txt2 = re.sub(r'(<color name="ic_launcher_background">)[^<]*(</color>)', rf'\g<1>{BG}\g<2>', txt)
    colors.write_text(txt2)

    # tvOS : image stack de l'icône et Top Shelf.
    brand = ROOT / 'tvos/Runner/Assets.xcassets/AppIcon.brandassets'
    for p in sorted(brand.rglob('*.png')):
        rel = str(p.relative_to(ROOT))
        name = p.name.lower()
        fn = back if name.startswith('back') else empty if name.startswith('middle') else \
            front if name.startswith('front') else banner
        put(rel, fn)

    # iOS et macOS (Icon Composer) : marque seule, fond sombre.
    for plat in ('ios', 'macos'):
        icon = ROOT / f'{plat}/natchofin.icon'
        (icon / 'Assets/natchofin-cropped.svg').write_text(scene(700, 700, bg=False, mark_frac=0.98))
        meta = json.loads((icon / 'icon.json').read_text())
        meta['fill'] = {'solid': 'srgb:0.06275,0.06275,0.09412,1.00000'}
        (icon / 'icon.json').write_text(json.dumps(meta, indent=2) + '\n')
        done.append(f'{plat}/natchofin.icon')

    # Windows.
    ico = ROOT / 'windows/runner/resources/app_icon.ico'
    big = subprocess.run(['rsvg-convert', '-w', '256', '-h', '256'], input=full(256, 256).encode(),
                         capture_output=True, check=True).stdout
    Image.open(io.BytesIO(big)).save(ico, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    done.append(str(ico.relative_to(ROOT)))

    print('\n'.join(done))
    print(f'{len(done)} fichiers générés')
    return 0


if __name__ == '__main__':
    sys.exit(main())
