#!/usr/bin/env bash
# Rebuild assets/AppIcon.icns from the lighthouse art: crop and mask (mkicon), resize (sips), pack (iconutil).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
go run ./tools/mkicon assets/cc-icon-lighthouse-source.png assets/icon-1024.png
set_dir="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$set_dir"
for pair in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x 128:icon_128x128 256:icon_128x128@2x \
            256:icon_256x256 512:icon_256x256@2x 512:icon_512x512 1024:icon_512x512@2x; do
  sips -z "${pair%%:*}" "${pair%%:*}" assets/icon-1024.png --out "$set_dir/${pair##*:}.png" >/dev/null
done
iconutil -c icns "$set_dir" -o assets/AppIcon.icns
echo "wrote assets/AppIcon.icns"
