#!/bin/bash
# Instala el ayudante de ventiladores de NVMetrics NVG (curva desde 50 °C) como servicio de arranque.
#   ./fan-install.command                    construye e instala (pide tu contraseña una vez)
#   ./fan-install.command --solo-construir   construye y lee la tarjeta una vez con la copia; no instala nada
# Quitar: ./fan-uninstall.command
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
X=${XNVG:-$HOME/xnu-nvg}
VER=620.85.02
W=$HOME/xnu-nvg-work/fan-runtime      # copia aparte de la rama, para no tocar tu checkout
S=$HOME/xnu-nvg-work/fan-stage        # lo que se copiará, tal cual
D=/Library/PrivilegedHelperTools/org.nvmetrics.nvg
P=/Library/LaunchDaemons/org.nvmetrics.nvg.fan.plist
LOG=/Library/Logs/org.nvmetrics.nvg.fan.log
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(uname -s)" = Darwin ] || die "esto es para el Mac"
[ "$(id -u)" != 0 ] || die "ejecútalo sin sudo; pide la contraseña él solo"
[ -d "$X/vendor-local/$VER" ] || die "falta $X/vendor-local/$VER (o define XNVG=carpeta de xnu-nvg)"

git -C "$X" fetch -q origin claude/nvga-24H241
REF=$(git -C "$X" rev-parse FETCH_HEAD)      # FETCH_HEAD is per worktree: $W does not see it
if [ -e "$W/.git" ]; then git -C "$W" checkout -q --detach "$REF"; else git -C "$X" worktree add -q --detach "$W" "$REF"; fi
grep -q nvg_root_fan_helper "$W/native/nvg_root.h" || die "la rama no lleva la excepción del ayudante"
[ -e "$W/vendor-local" ] || ln -s "$X/vendor-local" "$W/vendor-local"
echo "compilando el runtime (unos minutos)..."
# NVG_BUILD_ONLY as the driver package builds it: the runtime's own NVML test (not used here) dies on this Mac
NVG_BUILD_ONLY=1 "$W/native/build_inproc.sh" > "$HOME/xnu-nvg-work/fan-build.log" 2>&1 || die "no compila: ~/xnu-nvg-work/fan-build.log"
VD=$W/vendor-local/$VER; G=$W/build/cuda-gen/nvidia-ml; mkdir -p "$G"
python3 -I "$W/native/cuda/gen_cuda_dylib.py" "$VD/libnvidia-ml.so.$VER" "$G/nvg_cuda_stubs.S" "$G/nvg_cuda_names.h" macho '^nvml' >/dev/null
xcrun clang -arch x86_64 -std=c11 -O2 -fvisibility=hidden -I"$G" -dynamiclib -install_name @rpath/libnvidia-ml.dylib \
  '-DNVG_GUEST_SONAME="libnvidia-ml.so.1"' '-DNVG_DYLIB_NAME="libnvidia-ml.dylib"' \
  "$W/native/cuda/nvg_cuda_dylib.c" "$G/nvg_cuda_stubs.S" -o "$W/build/libnvidia-ml.dylib"

rm -rf "$S"; mkdir -p "$S/build" "$S/vendor-local/$VER"
for f in libnvg_vulkan.dylib libnvg_abi.dylib libnvg_tls.dylib libnvidia-ml.dylib "nvg-closure-$VER.manifest" nvg-optional-nvml.manifest; do
  cp "$W/build/$f" "$S/build/" || die "falta build/$f"
done
for m in $(awk '$1 == "M" { print $3 }' "$S/build/"*.manifest); do
  cp "$VD/$m" "$S/vendor-local/$VER/" || die "falta $m"
  [ ! -e "$VD/$m.nvgx" ] || cp "$VD/$m.nvgx" "$S/vendor-local/$VER/"
done
xcrun clang -arch x86_64 -std=c11 -O2 -Wall -Wextra "$H/nvmetrics_fan_guard.c" -o "$S/nvmetrics-fan-guard"
codesign -f -s - "$S/nvmetrics-fan-guard" "$S/build/"*.dylib >/dev/null 2>&1 || die "no se pudo firmar"

if [ "${1:-}" = --solo-construir ]; then
  xcrun clang -arch x86_64 -std=c11 -O2 -Wall "$H/nvmetrics_nvml.c" -o "$S.reader"
  L=$HOME/xnu-nvg-work/.gpu-lock
  mkdir "$L" 2>/dev/null || die "la GPU está ocupada: $(cat "$L/owner" 2>/dev/null)"
  echo "fan-install: lectura de prueba" > "$L/owner"; trap 'rm -rf "$L"' EXIT
  # --control and a closing stdin: the reader ends by itself and never keeps the lock
  sleep 8 | env -i NVMETRICS_NVML="$S/build/libnvidia-ml.dylib" "$S.reader" watch 2000 --control > "$S.lectura"
  head -1 "$S.lectura"; [ -s "$S.lectura" ] || die "la copia no lee la tarjeta"
  echo "construido en $S (nada instalado)"
  exit 0
fi

cat > "$S.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.nvmetrics.nvg.fan</string>
  <key>ProgramArguments</key><array><string>$D/nvmetrics-fan-guard</string><string>--curve</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>60</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PLIST
echo "instalando (contraseña de administrador):"
sudo /bin/sh -c "set -e
  launchctl bootout system/org.nvmetrics.nvg.fan 2>/dev/null || true
  rm -rf '$D'; mkdir -p /Library/PrivilegedHelperTools '$D'
  cp -R '$S/.' '$D/'
  chown -R root:wheel '$D'; chmod -R go-w '$D'
  cp '$S.plist' '$P'; chown root:wheel '$P'; chmod 644 '$P'
  : > '$LOG'
  launchctl bootstrap system '$P'"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sleep 2; grep -q "^listo:" "$LOG" && break; done
echo "--- registro ($LOG):"; tail -20 "$LOG"
if grep -q "^listo:" "$LOG"; then echo "OK: ayudante en marcha. Escribe \"curva: ...\" cada vez que cambia la velocidad."
else echo "NO ARRANCÓ: pega el registro en el chat. Para quitarlo: $H/fan-uninstall.command"; exit 1; fi
