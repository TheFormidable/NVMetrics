#!/bin/bash
# nvg/pasada.command: una sola pasada corta de NVMetrics NVG, después del candidato. Sin sudo y sin escribir en la
# tarjeta. Deja el resultado en ~/xnu-nvg-work/nvmetrics-pasada.txt
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd)
OUT=$HOME/xnu-nvg-work/nvmetrics-pasada.txt
L=$HOME/xnu-nvg-work/.gpu-lock
mkdir -p "$HOME/xnu-nvg-work"

# sonda de FPS: compila un NVGMetal de prueba de la rama (solo CPU, no instala nada)
X=$HOME/xnu-nvg; W=$HOME/xnu-nvg-work/xnu-nvg-mon; B=$HOME/xnu-nvg-work/nvmetrics-fps
build_fps() {
  git -C "$X" fetch -q origin claude/nvga-24H241 || return 1
  local ref a; ref=$(git -C "$X" rev-parse FETCH_HEAD)
  if [ -e "$W/.git" ]; then git -C "$W" checkout -qf --detach "$ref" || return 1
  else git -C "$X" worktree add -q --detach "$W" "$ref" || return 1; fi
  # el compilador de shaders ya construido; la sonda no compila shaders
  a=$(ls -t "$HOME"/xnu-nvg-work/*/build/libair2nvvm.a "$X"/build/libair2nvvm.a 2>/dev/null | grep -v xnu-nvg-mon | head -1)
  [ -n "$a" ] || return 1
  mkdir -p "$W/build" "$B"; cp "$a" "${a%.a}.link" "$W/build/" || return 1
  NVG_VULKAN_INCLUDE=$X/vendor-local/Vulkan-Headers/include "$W/metal/frontal/build_macos.sh" "$B" || return 1
  ln -sfn /Library/GPUBundles/NVGMetal.bundle/Contents/MacOS/libnvg_vulkan.dylib "$B/NVGMetal.bundle/Contents/MacOS/libnvg_vulkan.dylib"
  xcrun clang -arch x86_64 -O1 -fobjc-arc "$W/tools/tanda/sondas/fpsstats.m" -framework Foundation -framework Metal \
    -framework IOKit -o "$B/fpsstats"
}
echo "compilando la sonda de FPS (unos minutos)..."
rm -f "$B/fpsstats"
build_fps > "$HOME/xnu-nvg-work/nvmetrics-fps.log" 2>&1 || echo "La sonda de FPS no compila: ~/xnu-nvg-work/nvmetrics-fps.log"

mkdir "$L" 2>/dev/null || { echo "La GPU está ocupada: $(cat "$L/owner" 2>/dev/null)"; exit 1; }
echo "NVMetrics: pasada" > "$L/owner"; trap 'rm -rf "$L"' EXIT
exec > >(tee "$OUT") 2>&1
sw_vers -productVersion; git -C "$H" log --oneline -1
"$H/test_fan_guard.sh" | grep -E 'FALLA|fan guard' || { echo "FALLA: pruebas del ayudante; la pasada se para"; exit 1; }
"$H/test_tune.sh" || { echo "FALLA: pruebas de tune; la pasada se para"; exit 1; }
pkill -x NVMetrics; sleep 1
defaults write org.nvmetrics.nvg nvmetrics.overlay -bool true
"$H/Build.command" || { echo "FALLA: no construye o no lee"; exit 1; }
sleep 15
pgrep -x NVMetrics >/dev/null && echo "app en marcha" || echo "FALLA: la app se ha cerrado"
cat <<'FIN'
Mira y prueba (1 minuto): el panel de la esquina, ⌃⌥⌘R (registro), esperar 10 s, ⌃⌥⌘R otra vez,
⌃⌥⌘O (quitar y poner el panel) y «Gráficas…» en el menú.
Los FPS del panel y el voltaje saldrán vacíos hasta el próximo paquete del driver: es lo esperado.
FIN
read -r -p "¿Algo mal? Escríbelo (o solo Intro): " mal
echo "usuario: ${mal:-todo bien}"
csv=$(ls -t "$HOME/Library/Logs/NVMetrics/"*.csv 2>/dev/null | head -1)
if [ -n "$csv" ]; then echo "registro: $(($(wc -l < "$csv") - 1)) lecturas"; head -1 "$csv"; tail -2 "$csv"
else echo "sin registro CSV"; fi
ps -axo pid,%cpu,rss,comm | grep -E 'NVMetrics|nvmetrics-agent' | grep -v grep

# FPS y límite, sin instalar nada: la sonda carga el NVGMetal de prueba (metal/core/nvg_present_tick.h)
if [ -x "$B/fpsstats" ]; then "$B/fpsstats" "$B/NVGMetal.bundle"; else echo "FALLA: sin sonda de FPS"; fi

# la curva editable necesita el ayudante de esta versión (opcional; pide contraseña)
read -r -p "¿Reinstalar el ayudante de ventiladores para usar tu propia curva? [s/N] " r
if [ "$r" = s ] || [ "$r" = S ]; then
  trap - EXIT; rm -rf "$L"                     # el instalador compila varios minutos y no usa la GPU
  if "$H/fan-install.command"; then
    echo "Ahora en la app: Ventiladores, cambia un punto y Guardar (pide contraseña). Luego «La de siempre»."
    read -r -p "¿Guardó y los ventiladores obedecieron? " r2; echo "curva: ${r2:-sin respuesta}"
    tail -8 /Library/Logs/org.nvmetrics.nvg.fan.log
  fi
fi
echo "Resultado: $OUT"
