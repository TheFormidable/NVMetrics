#!/bin/bash
# nvg/potencia.command: instala el control de potencia y temperatura (ayudante y app) y lo comprueba: pone 110 W y
# 75 °C unos segundos, mira que la tarjeta los tome y vuelve a fábrica. Pide tu contraseña de administrador.
# Resultado en ~/xnu-nvg-work/nvmetrics-potencia.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
W=$HOME/xnu-nvg-work; OUT=$W/nvmetrics-potencia.txt; L=$W/.gpu-lock
APP="$HOME/Applications/NVMetrics NVG.app"; F=/Library/PrivilegedHelperTools/org.nvmetrics.nvg.power
LOG=/Library/Logs/org.nvmetrics.nvg.fan.log
mkdir -p "$W"
mkdir "$L" 2>/dev/null || { echo "La GPU está ocupada: $(cat "$L/owner" 2>/dev/null). Repite en unos minutos."; exit 1; }
echo "NVMetrics: potencia" > "$L/owner"; trap 'rm -rf "$L"' EXIT
exec > >(tee "$OUT") 2>&1
sw_vers -productVersion; git -C "$H" log --oneline -1
if ! "$H/test_fan_guard.sh" > "$W/nvmetrics-test.log" 2>&1; then
  grep -E 'FALLA|fan guard' "$W/nvmetrics-test.log" | head
  echo "FALLA: pruebas del ayudante; no se instala nada. Detalle: $W/nvmetrics-test.log"; exit 1
fi
tail -1 "$W/nvmetrics-test.log"
pkill -x NVMetrics; sleep 1
"$H/Build.command" --sin-abrir > "$W/nvmetrics-build.log" 2>&1 || { echo "FALLA: la app no compila: $W/nvmetrics-build.log"; exit 1; }
echo "app construida"
"$H/fan-install.command" || { echo "FALLA: no se instaló el ayudante"; exit 1; }

agent="$APP/Contents/Resources/nvmetrics-agent"
now() { sleep 3 | "$agent" watch 1000 --control 2>/dev/null | tail -1; }
value() { printf '%s' "$1" | sed -n "s/.*\"$2\":\([0-9.]*\).*/\1/p"; }
echo "prueba: 110 W y 75 °C unos segundos (contraseña si la pide)"
if sudo /bin/sh -c "echo 'power=110 temp=75' > $F && chown root:wheel $F && chmod 644 $F"; then
  sleep 6; a=$(now)
  p=$(value "$a" power_limit_w); t=$(value "$a" temp_target_c)
  [ "${p%.*}" = 110 ] && echo "potencia PASS (limite $p W)" || echo "potencia FALLA (limite ${p:-?} W)"
  if [ -z "$t" ]; then echo "temperatura: esta tarjeta no da el objetivo"
  elif [ "$t" = 75 ]; then echo "temperatura PASS (objetivo 75 C)"; else echo "temperatura FALLA (objetivo $t C)"; fi
  sudo rm -f "$F"; sleep 6; b=$(now)
  p=$(value "$b" power_limit_w); t=$(value "$b" temp_target_c)
  [ "${p%.*}" = 130 ] && echo "vuelta a fabrica PASS (130 W${t:+, $t C})" || echo "vuelta a fabrica FALLA (${p:-?} W)"
else echo "FALLA: sin contraseña no se prueba"; fi
grep -E 'potencia|temperatura' "$LOG" | tail -6
grep -q '^curva:' "$LOG" && echo "ventiladores: curva activa"
open "$APP"
echo "Listo: en el menú de NVMetrics, pestaña Panel, «Potencia y temperatura». Resultado: $OUT"
