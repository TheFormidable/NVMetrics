#!/bin/bash
# Pruebas del ayudante de ventiladores ya instalado (para después del candidato):
#   1. la tarjeta acepta una orden de velocidad y vuelve al automático
#   2. consumo en reposo sin y con el servicio
#   3. tras dormir y despertar: el servicio sigue y la tarjeta sigue aceptando órdenes
# El Mac se duerme y despierta solo (90 s). ./fan-test.command dormir  hace solo el 1 (el servicio) y el 3.
# Pide la contraseña una vez; resultado en ~/xnu-nvg-work/fan-test.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
D=${NVG_FAN_DIR:-/Library/PrivilegedHelperTools/org.nvmetrics.nvg}
P=${NVG_FAN_PLIST:-/Library/LaunchDaemons/org.nvmetrics.nvg.fan.plist}
LOG=${NVG_FAN_LOG:-/Library/Logs/org.nvmetrics.nvg.fan.log}
W=${NVG_WORK:-$HOME/xnu-nvg-work}
SECS=${NVG_IDLE_S:-120}
S=org.nvmetrics.nvg.fan
MODE=${1:-todo}
T=$W/fan-test; OUT=$W/fan-test.txt; L=$W/.gpu-lock; bad=0
die() { echo "ERROR: $*" >&2; exit 1; }
[ -x "$D/nvmetrics-fan-guard" ] && [ -e "$P" ] || die "el ayudante no está instalado (./fan-install.command)"
mkdir -p "$T" || die "no puedo crear $T"
xcrun clang -arch x86_64 -std=c11 -O2 -Wall "$H/nvmetrics_nvml.c" -o "$T/reader" || die "no compila el lector"
mkdir "$L" 2>/dev/null || die "la GPU está ocupada: $(cat "$L/owner" 2>/dev/null)"
echo "fan-test: pruebas del ayudante" > "$L/owner"
KEEP=
loaded() { sudo launchctl print "system/$S" >/dev/null 2>&1; }
start_service() { loaded || sudo launchctl bootstrap system "$P"; }
finish() { [ -z "$WAS_ON" ] || start_service; [ -z "$KEEP" ] || { pkill -P "$KEEP" 2>/dev/null; kill "$KEEP" 2>/dev/null; }; rm -rf "$L"; }
WAS_ON=
trap finish EXIT
echo "contraseña de administrador:"; sudo -v || die "sin permiso de administrador"
( while sleep 50; do sudo -n true 2>/dev/null; done ) & KEEP=$!; disown "$KEEP"

! loaded || WAS_ON=1
# read_card SECONDS FILE: one reader, one NVML session, ends by itself when its input closes
read_card() { sleep "$1" | NVMETRICS_NVML="$D/build/libnvidia-ml.dylib" "$T/reader" watch 1000 --control > "$2" 2>/dev/null; }
ok() { echo "OK: $*"; }
no() { echo "FALLA: $*"; bad=1; }

# set 60 % through the installed helper (stdin mode), with the service stopped; then it must go back to AUTO
write_check() {
  sudo launchctl bootout "system/$S" 2>/dev/null; sleep 3
  read_card 14 "$T/rpm.json" & local reader=$!
  { echo "set 60"; for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 1; echo ping; done; } | sudo "$D/nvmetrics-fan-guard" > "$T/guard.txt" 2>&1
  local rc=$?
  wait "$reader"
  local spin
  spin=$(grep -cE '"fan_rpm":\[[1-9][0-9]*,[1-9][0-9]*\]' "$T/rpm.json")
  if [ "$rc" = 0 ] && grep -q "^manual 60" "$T/guard.txt" && grep -q "automatico de NVIDIA confirmado" "$T/guard.txt" && [ "$spin" -gt 0 ]; then
    ok "la tarjeta acepta la orden (60 %, $(grep -oE '"fan_rpm":\[[0-9,]+\]' "$T/rpm.json" | tail -1)) y vuelve al automático"
  else
    no "la orden de velocidad (código $rc, muestras girando $spin):"
    grep -E "^(listo|manual|rechazado|fallo|fan-guard|la tarjeta|automatico)" "$T/guard.txt"
  fi
}
# sleeps only once the wake is scheduled; kern.waketime changes when the Mac has been asleep
sleep_cycle() {
  local before t0 took
  before=$(sysctl -n kern.waketime)
  sudo pmset relative wake 90 || { no "no se pudo programar el despertar: no duermo el Mac"; return 1; }
  echo "El Mac se duerme en 10 s y despierta solo en un minuto y medio. Si no despierta, pulsa una tecla."
  sleep 10
  t0=$(date +%s)
  pmset sleepnow >/dev/null
  while [ "$(sysctl -n kern.waketime)" = "$before" ]; do
    [ $(($(date +%s) - t0)) -lt 120 ] || { no "el Mac no llegó a dormirse"; return 1; }
    sleep 2
  done
  took=$(($(date +%s) - t0))
  if [ "$took" -le 150 ]; then ok "despertó solo ($took s)"
  else echo "AVISO: despertó a los $took s: el despertar programado no funcionó (¿lo despertaste tú?)"; fi
  sleep 10
}
pids() { pgrep -f "$D/nvmetrics-fan-guard" | tr '\n' ' '; }
idle_stats() {
  python3 -I - "$1" "$2" <<'PY'
import json, statistics, sys
rows = []
for line in open(sys.argv[2]):
    try: rows.append(json.loads(line))
    except ValueError: pass
w = [r["power_w"] for r in rows if r.get("power_w") is not None]
p = [r.get("pstate") for r in rows]
t = [r["temp_gpu_c"] for r in rows if r.get("temp_gpu_c") is not None]
if not w or not t: sys.exit("reposo %s: sin lecturas" % sys.argv[1])
print("reposo %s: mediana %.1f W, P8 %d %%, temperatura %d -> %d C (máx %d), %d lecturas"
      % (sys.argv[1], statistics.median(w), 100 * p.count(8) // len(p), t[0], t[-1], max(t), len(rows)))
PY
}

# a stopped helper has nothing to survive the sleep: say how to start it and leave the Mac awake
if [ "$MODE" = dormir ] && ! loaded; then
  die "el ayudante está parado. Arráncalo y repite: sudo launchctl enable system/$S && sudo launchctl bootstrap system $P"
fi
run() {
  echo "== 1. servicio y orden de velocidad =="
  if loaded && grep -q "^listo:" "$LOG"; then ok "servicio en marcha"; else no "el servicio no está en marcha (ver $LOG)"; fi
  if [ "$MODE" != dormir ]; then
    write_check
    echo "== 2. reposo ($SECS s sin servicio y $SECS s con él; no toques el Mac) =="
    read_card "$SECS" "$T/sin.json"; idle_stats "sin servicio" "$T/sin.json" || bad=1
    start_service; sleep 2
    read_card "$SECS" "$T/con.json"; idle_stats "con servicio" "$T/con.json" || bad=1
  fi
  echo "== 3. dormir =="
  local was; was=$(pids)
  sleep_cycle || { start_service; echo "RESULTADO: hay fallos"; return; }
  if loaded; then ok "el servicio sigue cargado tras despertar"; else no "el servicio desapareció al dormir"; fi
  if [ "$(pids)" = "$was" ]; then echo "los mismos procesos que antes de dormir"
  else echo "AVISO: launchd relanzó el ayudante al despertar (antes: $was, ahora: $(pids))"; fi
  read_card 8 "$T/despierto.json"; idle_stats "recién despierto" "$T/despierto.json" || bad=1
  write_check
  start_service; sleep 3
  echo "--- últimas líneas del registro:"; grep -E "^(listo|curva|fallo|fan-guard|la tarjeta|automatico)" "$LOG" | tail -6
  if [ "$bad" = 0 ]; then echo "RESULTADO: todo OK"; else echo "RESULTADO: hay fallos"; fi
}
run > >(tee "$OUT") 2>&1
sleep 1
[ "$bad" = 0 ] && grep -q "RESULTADO: todo OK" "$OUT"
