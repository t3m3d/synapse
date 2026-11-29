#!/usr/bin/env bash
# Package a Synapse aarch64 build as a .kpkg for ayo (KryptOS package manager).
#
# Usage:
#   tools/package-linux-aarch64-kpkg.sh dist/synapse-158.0a1-linux-aarch64.tar.xz
#
# Run on the aarch64 host that built Synapse. Requires:
#   - a KryptOS root to compare libraries against (default /mnt/lfs)
#   - libasound.so.2 built against glibc <= the KryptOS glibc. Ubuntu 26.10's
#     build needs glibc 2.43; Debian bookworm's needs 2.34 and works:
#       curl -fsSLO http://deb.debian.org/debian/pool/main/a/alsa-lib/libasound2_1.2.8-1+b1_arm64.deb
#       dpkg-deb -x libasound2_1.2.8-1+b1_arm64.deb /tmp/alsa
#     Point SYNAPSE_ALSA_LIB at the extracted libasound.so.2.0.0.
#
# Output: ./synapse-<version>.kpkg
set -euo pipefail

tarball=${1:?usage: package-linux-aarch64-kpkg.sh <synapse-linux-aarch64.tar.xz>}
version=${SYNAPSE_VERSION:-158.0a1}
kryptos_root=${SYNAPSE_KRYPTOS_ROOT:-/mnt/lfs}
alsa_lib=${SYNAPSE_ALSA_LIB:-/tmp/alsa/usr/lib/aarch64-linux-gnu/libasound.so.2.0.0}
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

[[ $(uname -s) == Linux && $(uname -m) == aarch64 ]] ||
    { echo "run on Linux aarch64" >&2; exit 1; }
[[ -f $tarball ]] || { echo "missing tarball: $tarball" >&2; exit 1; }
[[ -d $kryptos_root/usr/lib ]] ||
    { echo "missing KryptOS root: $kryptos_root" >&2; exit 1; }
[[ -f $alsa_lib ]] || { echo "missing libasound.so.2: $alsa_lib" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stage=$work/stage
dist=$work/synapse
mkdir -p "$dist"
tar -C "$dist" --strip-components=1 -xf "$tarball"

mkdir -p "$stage/opt/synapse/lib" \
         "$stage/opt/synapse/share/glib-2.0/schemas" \
         "$stage/usr/bin" \
         "$stage/usr/share/applications" \
         "$stage/usr/share/icons/hicolor/128x128/apps"

cp -a "$dist/." "$stage/opt/synapse/"

python3 "$here/bundle-runtime.py" \
    --dist "$stage/opt/synapse" \
    --kryptos-root "$kryptos_root" \
    --out "$stage/opt/synapse/lib"

cp "$alsa_lib" "$stage/opt/synapse/lib/libasound.so.2"
chmod 755 "$stage/opt/synapse/lib/libasound.so.2"

# GTK needs org.gtk.Settings.*; KryptOS ships no compiled schemas.
cp /usr/share/glib-2.0/schemas/gschemas.compiled \
   "$stage/opt/synapse/share/glib-2.0/schemas/"

cat > "$stage/opt/synapse/lib/README.bundled" <<'EOF'
Bundled runtime libraries
=========================
KryptOS ships a Wayland-only desktop without GTK3, the X11 client libraries,
or ALSA. The Synapse aarch64 build is a Gecko/Firefox build and links those
libraries, so this package carries them in /opt/synapse/lib and the launcher
prepends that directory to LD_LIBRARY_PATH.

Libraries are unmodified copies from the build host. Licenses:
GTK3/GDK3/ATK/AT-SPI are LGPL-2.1-or-later; libepoxy is MIT; libX11 and the
X.org client libraries are MIT/X11; ALSA is LGPL-2.1-or-later. Replace this
bundle with native KryptOS packages when the image provides GTK3 and the
X11/ALSA runtime.
EOF

cat > "$stage/usr/bin/synapse" <<'EOF'
#!/bin/sh
# Synapse launcher.
HERE=${SYNAPSE_HOME:-/opt/synapse}
export LD_LIBRARY_PATH="$HERE/lib:$HERE${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export GSETTINGS_SCHEMA_DIR="$HERE/share/glib-2.0/schemas${GSETTINGS_SCHEMA_DIR:+:$GSETTINGS_SCHEMA_DIR}"
export MOZ_ENABLE_WAYLAND="${MOZ_ENABLE_WAYLAND:-1}"
exec "$HERE/synapse" "$@"
EOF
chmod 755 "$stage/usr/bin/synapse"

cat > "$stage/usr/share/applications/synapse.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Synapse
GenericName=Web Browser
Comment=Privacy-focused browser built on Gecko
Exec=synapse %u
Icon=synapse
Terminal=false
Categories=Network;WebBrowser;
MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
StartupNotify=true
StartupWMClass=Synapse
EOF

cp "$dist/browser/chrome/icons/default/default128.png" \
   "$stage/usr/share/icons/hicolor/128x128/apps/synapse.png"

chmod 644 "$stage/usr/share/applications/synapse.desktop" \
           "$stage/usr/share/icons/hicolor/128x128/apps/synapse.png"

out="synapse-$version.kpkg"
tar -C "$stage" --owner=0 --group=0 --numeric-owner -czf "$out" .
echo "built $PWD/$out ($(du -h "$out" | cut -f1))"
sha256sum "$out"
