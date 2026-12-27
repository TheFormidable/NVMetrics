#!/bin/bash
# nvg/pasada.command: una sola pasada corta de NVMetrics NVG, después del candidato. Sin sudo y sin escribir en la
# tarjeta. Deja el resultado en ~/xnu-nvg-work/nvmetrics-pasada.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
OUT=$HOME/xnu-nvg-work/nvmetrics-pasada.txt
L=$HOME/xnu-nvg-work/.gpu-lock
mkdir -p "$HOME/xnu-nvg-work"
mkdir "$L" 2>/dev/null || { echo "La GPU está ocupada: $(cat "$L/owner" 2>/dev/null)"; exit 1; }
echo "NVMetrics: pasada" > "$L/owner"; trap 'rm -rf "$L"' EXIT
exec > >(tee "$OUT") 2>&1
sw_vers -productVersion; git -C "$H" log --oneline -1
"$H/test_fan_guard.sh" | tail -3; "$H/test_tune.sh"
pkill -x NVMetrics; sleep 1
defaults write org.nvmetrics.nvg nvmetrics.overlay -bool true
"$H/Build.command" || { echo "FALLA: no construye o no lee"; exit 1; }
sleep 15
pgrep -x NVMetrics >/dev/null && echo "app en marcha" || echo "FALLA: la app se ha cerrado"
cat <<'FIN'
Mira y prueba (1 minuto): el panel de la esquina, ⌃⌥⌘R (registro), esperar 10 s, ⌃⌥⌘R otra vez,
⌃⌥⌘O (quitar y poner el panel) y «Gráficas…» en el menú.
FIN
read -r -p "¿Algo mal? Escríbelo (o solo Intro): " mal
echo "usuario: ${mal:-todo bien}"
csv=$(ls -t "$HOME/Library/Logs/NVMetrics/"*.csv 2>/dev/null | head -1)
if [ -n "$csv" ]; then echo "registro: $(($(wc -l < "$csv") - 1)) lecturas"; head -1 "$csv"; tail -2 "$csv"
else echo "sin registro CSV"; fi
ps -axo pid,%cpu,rss,comm | grep -E 'NVMetrics|nvmetrics-agent' | grep -v grep

# FPS y límite, sin instalar nada: la sonda carga un NVGMetal de prueba (metal/core/nvg_present_tick.h)
B=$HOME/xnu-nvg-work/nvmetrics-fps
if [ -x "$B/fpsstats" ]; then "$B/fpsstats" "$B/NVGMetal.bundle"; else echo "sonda de FPS sin construir ($B)"; fi

# la curva editable necesita el ayudante de esta versión (opcional; pide contraseña)
read -r -p "¿Reinstalar el ayudante de ventiladores para usar tu propia curva? [s/N] " r
if [ "$r" = s ] || [ "$r" = S ]; then
  rm -rf "$L"                                  # el instalador no usa el cerrojo y sus compilaciones tardan
  if "$H/fan-install.command"; then
    echo "Ahora en la app: Ventiladores, cambia un punto y Guardar (pide contraseña). Luego «La de siempre»."
    read -r -p "¿Guardó y los ventiladores obedecieron? " r2; echo "curva: ${r2:-sin respuesta}"
    tail -8 /Library/Logs/org.nvmetrics.nvg.fan.log
  fi
  mkdir "$L" 2>/dev/null
fi
echo "Resultado: $OUT"
