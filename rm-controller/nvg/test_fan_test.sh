#!/bin/bash
# nvg/test_fan_test.sh: fan-test.command against stand-ins (no GPU, no root, no launchd).
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; L="-ldl"; [ "$(uname -s)" = Darwin ] && L=""
mkdir -p "$T/bin" "$T/d/build" "$T/work"
$CC -std=c11 -Wall -shared -fPIC "$H/fake_nvml.c" -o "$T/d/build/libnvidia-ml.dylib" || exit 1
$CC -std=c11 -Wall -shared -fPIC "$H/fake_nvml_fan.c" -o "$T/fan.so" || exit 1
$CC -std=c11 -Wall -DNVG_FAN_TEST "$H/nvmetrics_fan_guard.c" -o "$T/d/nvmetrics-fan-guard" $L || exit 1
printf '#!/bin/sh\n[ "$1" = -v ] && exit 0; [ "$1" = -n ] && shift; exec "$@"\n' > "$T/bin/sudo"
cat > "$T/bin/launchctl" <<'S'
#!/bin/sh
echo "$1" >> "$LAUNCH_LOG"
case $1 in bootstrap) : > "$LAUNCH_LOG.on";; bootout) rm -f "$LAUNCH_LOG.on";; print) [ -e "$LAUNCH_LOG.on" ] && echo "	state = running" || exit 1;; esac
S
printf '#!/bin/sh\nshift 4\nexec %s "$@" %s\n' "$CC" "$L" > "$T/bin/xcrun"    # xcrun clang -arch x86_64 ARGS...
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" NVG_FAN_DIR="$T/d" NVG_FAN_PLIST="$T/plist" NVG_FAN_LOG="$T/fan.log" NVG_WORK="$T/work" NVG_IDLE_S=3
export NVMETRICS_NVML="$T/fan.so" FAKE_DIR="$T" FAKE_LOG="$T/writes" LAUNCH_LOG="$T/launch"
n=0; fail=0
check() { n=$((n+1)); if ! eval "$2"; then fail=$((fail+1)); echo "FALLA: $1"; cat "$T/out"; fi; }
run() { : > "$T/writes"; : > "$LAUNCH_LOG.on"; echo "listo: 2 ventiladores en AUTO" > "$T/fan.log"; : > "$T/plist"; echo "" | "$H/fan-test.command" > "$T/out" 2>&1; RC=$?; }

run
check "todo bien: termina sin error" '[ "$RC" = 0 ]'
check "la orden de velocidad se escribe y se suelta" 'grep -q "^set 0 60" "$T/writes" && tail -1 "$T/writes" | grep -q "^auto 1"'
check "da el resultado de la orden, antes y despues de dormir" '[ "$(grep -c "^OK: la tarjeta acepta" "$T/out")" = 2 ]'
check "compara el reposo sin y con servicio" 'grep -q "^reposo sin servicio: mediana 51.5 W" "$T/out" && grep -q "^reposo con servicio:" "$T/out"'
check "deja el servicio puesto y el cerrojo libre" '[ -e "$LAUNCH_LOG.on" ] && [ ! -e "$T/work/.gpu-lock" ]'
check "guarda el resultado" 'grep -q "RESULTADO: todo OK" "$T/work/fan-test.txt"'
: > "$T/readonly"; run; rm -f "$T/readonly"
check "si la tarjeta rechaza la orden lo dice y falla" '[ "$RC" != 0 ] && grep -q "^FALLA: la orden" "$T/out" && [ -e "$LAUNCH_LOG.on" ]'
FAKE_NVML_STOPPED=1 run
check "si los ventiladores no giran, falla" '[ "$RC" != 0 ] && grep -q "^FALLA: la orden" "$T/out"'
mkdir "$T/work/.gpu-lock"; echo otro > "$T/work/.gpu-lock/owner"; run
check "con la GPU ocupada no toca nada y deja el cerrojo ajeno" '[ "$RC" != 0 ] && [ ! -s "$T/writes" ] && [ "$(cat "$T/work/.gpu-lock/owner")" = otro ]'
echo "fan test: $((n-fail))/$n"; [ "$fail" = 0 ]
