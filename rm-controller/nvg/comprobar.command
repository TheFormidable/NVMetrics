#!/bin/bash
# nvg/comprobar.command: tras el reinicio con contador de FPS y NvAPI en el driver, comprueba en un minuto los FPS del
# panel (y el límite), el voltaje y el registro CSV. Sin sudo y sin escribir en la tarjeta.
# Resultado en ~/xnu-nvg-work/nvmetrics-comprobar.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
W=$HOME/xnu-nvg-work; OUT=$W/nvmetrics-comprobar.txt; L=$W/.gpu-lock; T=$W/nvmetrics-fps
APP="$HOME/Applications/NVMetrics NVG.app"; LOGS="$HOME/Library/Logs/NVMetrics"
GPU=/Library/GPUBundles/NVGMetal.bundle
mkdir -p "$T"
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
git -C "$HOME/xnu-nvg" fetch -q origin claude/project-thread-3knjfz &&
  git -C "$HOME/xnu-nvg" show FETCH_HEAD:tools/tanda/sondas/fpsstats.m > "$T/fpsstats.m" &&
  xcrun clang -arch x86_64 -O1 -fobjc-arc "$T/fpsstats.m" -framework Foundation -framework Metal -framework IOKit \
    -o "$T/fpsstats" || echo "FALLA: no compila la sonda de FPS"

[ -d "$APP" ] || "$H/Build.command" || { echo "FALLA: no construye la app"; exit 1; }
pkill -x NVMetrics; sleep 1
defaults write org.nvmetrics.nvg nvmetrics.overlay -bool true
mark=$T/marca; : > "$mark"
open "$APP"; sleep 6
newcsv() { find "$LOGS" -name '*.csv' -newer "$mark" 2>/dev/null | tail -1; }

read -r -p "Pulsa ⌃⌥⌘R (empieza el registro) y después Intro aquí: " _
how="⌃⌥⌘R"; sleep 3
if [ -z "$(newcsv)" ]; then
  echo "AVISO: ⌃⌥⌘R no creó el registro"
  read -r -p "En el menú de NVMetrics pulsa «Empezar registro CSV» y después Intro: " _
  how="menú"; sleep 3
fi
echo "mira el panel de la esquina: durante 10 segundos debe marcar unos 50 FPS"
for _ in 1 2 3; do "$T/fpsstats" "$GPU" | tail -1; done
sleep 4
read -r -p "Para el registro (igual que lo empezaste) y escribe lo que veas mal (o solo Intro): " mal
echo "usuario: ${mal:-todo bien}"

csv=$(newcsv)
if [ -z "$csv" ]; then echo "FALLA: sin registro CSV"; else
  echo "registro ($how): $(($(wc -l < "$csv") - 1)) lecturas"
  awk -F, -v volt=$volt 'NR == 1 { for (i = 1; i <= NF; i++) c[$i] = i; next }
    { if ($c["fps"] > 45 && $c["fps"] < 55) f++; v = $c["voltage_mv"]; if (v > 0) { n++; if (!lo || v < lo) lo = v; if (v > hi) hi = v }
      p = $c["power_w"]; ps = $c["pstate"] }
    END { print (f ? "FPS PASS (" f " lecturas a ~50)" : "FPS FALLA")
          print (n ? "voltaje PASS (" lo " a " hi " mV)" : volt ? "voltaje FALLA" : "voltaje PENDIENTE (proximo paquete)")
          print "ultima lectura: P" ps ", " p " W" }' "$csv"
fi
echo "Resultado: $OUT"
