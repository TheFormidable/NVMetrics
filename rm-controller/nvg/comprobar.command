#!/bin/bash
# nvg/comprobar.command: comprueba sin preguntar nada los FPS (contador y límite), el voltaje y el registro CSV.
# Sin sudo y sin escribir en la tarjeta. Espera su turno de GPU, construye la app, la prueba y la deja como estaba.
# Resultado en ~/xnu-nvg-work/nvmetrics-comprobar.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
W=$HOME/xnu-nvg-work; OUT=$W/nvmetrics-comprobar.txt; L=$W/.gpu-lock; T=$W/nvmetrics-fps
APP="$HOME/Applications/NVMetrics NVG.app"; LOGS="$HOME/Library/Logs/NVMetrics"
GPU=/Library/GPUBundles/NVGMetal.bundle
mkdir -p "$T"
# turno de GPU: si está cogida se espera; al quedar libre, 2 minutos de margen para quien iba delante
waited=0
while [ -d "$L" ]; do
  echo "esperando la GPU: $(cat "$L/owner" 2>/dev/null)"
  while [ -d "$L" ]; do sleep 30; done
  sleep 120
  waited=1
done
[ $waited = 1 ] && echo "GPU libre"
mkdir "$L" 2>/dev/null || { echo "La GPU está ocupada: $(cat "$L/owner" 2>/dev/null)"; exit 1; }
echo "NVMetrics: comprobar" > "$L/owner"; trap 'rm -rf "$L"' EXIT
exec > >(tee "$OUT") 2>&1
sw_vers -productVersion; git -C "$H" log --oneline -1
# NvAPI necesita libstdc++ y libgcc_s en el paquete instalado
volt=1
for m in nvapi stdcxx gccs; do [ -r "$GPU/Contents/MacOS/nvg-optional-$m.manifest" ] || volt=0; done
[ $volt = 1 ] && echo "driver con NvAPI completa" || echo "este paquete del driver no trae todo lo del voltaje"
[ -e "$HOME/.nvmetrics-volt-guard" ] && echo "AVISO: voltaje desactivado por una caída anterior (~/.nvmetrics-volt-guard)"

# sonda: 150 cuadros con límite 50 sobre el NVGMetal instalado
rm -f "$T/fpsstats"   # nunca medir con una sonda vieja
git -C "$HOME/xnu-nvg" fetch -q origin claude/nvga-24H241 &&
  git -C "$HOME/xnu-nvg" show FETCH_HEAD:tools/tanda/sondas/fpsstats.m > "$T/fpsstats.m" &&
  xcrun clang -arch x86_64 -O1 -fobjc-arc "$T/fpsstats.m" -framework Foundation -framework Metal -framework IOKit \
    -o "$T/fpsstats" || echo "FALLA: no compila la sonda de FPS"

was=0; pgrep -x NVMetrics >/dev/null && was=1
pkill -x NVMetrics; sleep 1
"$H/Build.command" --sin-abrir || { echo "FALLA: no construye la app"; [ $was = 1 ] && [ -d "$APP" ] && open "$APP"; exit 1; }
defaults write org.nvmetrics.nvg nvmetrics.overlay -bool true
mark=$T/marca; : > "$mark"; sleep 1
open "$APP" --args -nvmetrics.autolog YES; sleep 10
for _ in 1 2 3 4; do "$T/fpsstats" "$GPU" | tail -1; done
sleep 20                                     # lecturas en reposo
pgrep -x NVMetrics >/dev/null && echo "app en marcha" || echo "FALLA: la app se ha cerrado"
pkill -x NVMetrics; sleep 2
[ $was = 1 ] && open "$APP"                  # como estaba, sin registro

csv=$(find "$LOGS" -name '*.csv' -newer "$mark" 2>/dev/null | tail -1)
if [ -z "$csv" ]; then echo "FALLA: sin registro CSV"; else
  echo "registro CSV PASS: $(($(wc -l < "$csv") - 1)) lecturas ($csv)"
  awk -F, -v volt=$volt 'NR == 1 { for (i = 1; i <= NF; i++) c[$i] = i; next }
    { if ($c["fps"] > 0) f++; if ($c["fps"] > 45 && $c["fps"] < 55) g++
      v = $c["voltage_mv"]; if (v > 0) { n++; if (!lo || v < lo) lo = v; if (v > hi) hi = v }
      p = $c["power_w"]; ps = $c["pstate"] }
    END { print (f ? "FPS PASS (" f " lecturas con FPS, " g + 0 " a ~50)" : "FPS FALLA")
          print (n ? "voltaje PASS (" lo " a " hi " mV)" : volt ? "voltaje FALLA" : "voltaje PENDIENTE (proximo paquete)")
          print "ultima lectura: P" ps ", " p " W" }' "$csv"
fi
echo "Resultado: $OUT"
