#!/bin/zsh
# Regenerates the app icon (Resources/AppIcon.icns) and the README icon (docs/icon.png)
# from icon/spiral-dark-icon.svg. Needs rsvg-convert (brew install librsvg).
# Run again only when the icon changes: the .icns is committed, so build.sh does not need it.
set -e
cd "$(dirname "$0")"
python3 gen_spiral.py >/dev/null
ISET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ISET"
for s in 16 32 128 256 512; do
  rsvg-convert -w $s -h $s spiral-dark-icon.svg -o "$ISET/icon_${s}x${s}.png"
  rsvg-convert -w $((s * 2)) -h $((s * 2)) spiral-dark-icon.svg -o "$ISET/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$ISET" -o ../Resources/AppIcon.icns
rsvg-convert -w 256 -h 256 spiral-dark-icon.svg -o ../docs/icon.png
rm -rf "$(dirname "$ISET")"
echo "OK -> Resources/AppIcon.icns, docs/icon.png"
