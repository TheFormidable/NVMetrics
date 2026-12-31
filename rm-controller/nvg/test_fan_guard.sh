#!/bin/bash
# nvg/test_fan_guard.sh: the fan guard against a stand-in NVML; no GPU, nothing privileged.
set -uo pipefail
trap '' PIPE
H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; L="-ldl"; [ "$(uname -s)" = Darwin ] && L=""
$CC -std=c11 -Wall -Wextra -Werror -shared -fPIC "$H/fake_nvml_fan.c" -o "$T/fake.so" || exit 1
$CC -std=c11 -Wall -Wextra -Werror -DNVG_FAN_TEST -DHEARTBEAT_MS=1500 -DHANG_S=2 -DCURVE_MS=300 -DTUNE_EVERY=4 "$H/nvmetrics_fan_guard.c" -o "$T/guard" $L || exit 1
export NVMETRICS_NVML="$T/fake.so" FAKE_DIR="$T" FAKE_LOG="$T/log" NVMETRICS_CURVE="$T/curve"
export NVMETRICS_POWER="$T/power" NVMETRICS_TUNE_STATE="$T/state"
n=0; fail=0
start() { : > "$T/log"; rm -f "$T/hot" "$T/hang" "$T/setfail" "$T/temp" "$T/notemp" "$T/lost" "$T/readonly" "$T/stuck" "$T/in"; mkfifo "$T/in"; "$T/guard" < "$T/in" > "$T/out" 2>&1 & G=$!; exec 3> "$T/in"; sleep 0.4; }
say() { echo "$1" >&3; sleep 0.3; }
# a guard that does not end by itself is a failure, not a hung test
finish() {
  exec 3>&-
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do kill -0 "$G" 2>/dev/null || break; sleep 0.2; done
  if kill -0 "$G" 2>/dev/null; then n=$((n+1)); fail=$((fail+1)); echo "FALLA: el ayudante no sale al cerrarse la entrada"; pkill -9 -P "$G"; kill -9 "$G"; fi
  wait "$G" 2>/dev/null; RC=$?
}
check() { n=$((n+1)); if ! eval "$2"; then fail=$((fail+1)); echo "FALLA: $1"; echo "-- log"; cat "$T/log"; echo "-- out"; cat "$T/out"; fi; }
ends_auto() { [ "$(tail -2 "$T/log" | tr '\n' ' ')" = "auto 0 0 auto 1 0 " ]; }
sets() { grep -c '^set' "$T/log"; }

start; finish
check "arrancar solo pone AUTO" '[ "$(sets)" = 0 ] && ends_auto'
start; say "set 50"; check "set escribe los dos ventiladores" 'grep -q "^set 0 50" "$T/log" && grep -q "^set 1 50" "$T/log"'; finish
check "cerrar la app vuelve a AUTO" 'ends_auto && [ "$RC" = 0 ]'
start; say "set 29"; say "set 101"; say "set 50x"; say "hola"; check "valores fuera de 30..100 no escriben" '[ "$(sets)" = 0 ]'; finish
start; say "set 60"; sleep 2.2; check "sin señales de la app vuelve a AUTO y sale" 'ends_auto && ! kill -0 "$G" 2>/dev/null'; finish
start; say "set 60"; for i in 1 2 3 4 5 6 7; do say ping; done; check "ping mantiene el manual" 'kill -0 "$G" && [ "$(tail -1 "$T/log")" = "set 1 60" ]'; finish
start; say "set 40"; : > "$T/hot"; sleep 1; check "temperatura alta vuelve a AUTO" 'ends_auto && ! kill -0 "$G" 2>/dev/null'; finish
start; : > "$T/hot"; say "set 40"; check "caliente no deja empezar manual" '[ "$(sets)" = 0 ]'; finish
start; say "set 50"; say auto; check "auto a peticion" 'ends_auto'; finish
start; say "set 50"; kill -TERM "$G"; wait "$G"; check "SIGTERM vuelve a AUTO" 'ends_auto'; exec 3>&-
start; say "set 50"; pkill -9 -P "$G"; sleep 0.8; check "si el trabajador muere, el supervisor pone AUTO" 'ends_auto'; finish
start; say "set 50"; kill -9 "$G"; wait "$G" 2>/dev/null; sleep 2.2; check "si matan al supervisor, el trabajador pone AUTO" 'ends_auto'; exec 3>&-
start; say "set 50"; : > "$T/hang"; for i in $(seq 1 40); do ends_auto && break; say ping 2>/dev/null; done; check "NVML colgada: se mata y AUTO" 'ends_auto && [ -e "$T/hang" ]'; rm -f "$T/hang"; finish
start; : > "$T/setfail"; say "set 50"; check "si un ventilador falla, AUTO en los dos" 'ends_auto'; finish
# curve mode (launchd): no app and no stdin; NVIDIA's AUTO below the band, our steps inside it
# never a fixed sleep here: a late tick (a busy Mac) would fail a check. Wait until the guard has read the temperature N
# more times (the fake appends a byte per read), or is gone.
reads() { wc -c < "$T/reads" 2>/dev/null || echo 0; }
ticks() { local want=$(($(reads) + $1)) i; for ((i = 0; i < 200; i++)); do [ "$(reads)" -ge "$want" ] && return; kill -0 "$G" 2>/dev/null || return 0; sleep 0.1; done; }
curve() { : > "$T/log"; rm -f "$T/hot" "$T/hang" "$T/setfail" "$T/notemp" "$T/lost" "$T/readonly" "$T/stuck"; echo "$1" > "$T/temp"; "$T/guard" --curve < /dev/null > "$T/out" 2>&1 & G=$!; ticks 3; }
at() { echo "$1" > "$T/temp.new"; mv "$T/temp.new" "$T/temp"; ticks 3; }
stop() { kill -TERM "$G" 2>/dev/null; wait "$G"; RC=$?; }
last() { [ "$(tail -2 "$T/log" | tr '\n' ' ')" = "set 0 $1 set 1 $1 " ]; }
alive() { kill -0 "$G" 2>/dev/null; }

curve 49; check "curva: por debajo de 50 no escribe y sigue viva" '[ "$(sets)" = 0 ] && alive'; stop
curve 50; check "curva: a 50 arranca al 35" 'last 35'
check "curva: deja escrito cada cambio" 'grep -q "curva: 50 C -> 35 %" "$T/out"'
at 46; check "curva: histeresis, a 46 sigue al 35 sin reescribir" '[ "$(sets)" = 2 ] && last 35'
at 45; check "curva: a 45 devuelve el AUTO de NVIDIA" 'ends_auto && alive'
at 49; check "curva: tras soltar no vuelve hasta 50" '[ "$(sets)" = 2 ]'
at 62; check "curva: a 62 va al 55" 'last 55'
at 56; check "curva: a 56 aun 55" 'last 55'
at 55; check "curva: a 55 baja al 45" 'last 45'
at 76; check "curva: a 75 o mas manda NVIDIA y sigue viva" 'ends_auto && alive'
at 71; check "curva: a 71 todavia manda NVIDIA" 'ends_auto'
at 70; check "curva: a 70 retoma al 85" 'last 85'
: > "$T/lost"; : > "$T/log"; ticks 3; check "curva: si la tarjeta vuelve sola a AUTO, reescribe" 'last 85'
stop; check "curva: SIGTERM vuelve a AUTO" 'ends_auto'
check "curva: al parar deja escrito que AUTO quedo confirmado" 'tail -1 "$T/out" | grep -q "automatico de NVIDIA confirmado"'
curve 60; : > "$T/notemp"; ticks 3; sleep 0.5; check "curva: sin temperatura, AUTO y sale" 'ends_auto && ! alive'; stop
check "curva: sin temperatura sale con error (launchd relanza)" '[ "$RC" != 0 ]'
curve 40; : > "$T/setfail"; at 60; check "curva: si un ventilador falla, AUTO y sale" 'ends_auto && ! alive'; stop
check "curva: si la tarjeta no admite escribir, sale sin error (launchd no insiste)" '[ "$RC" = 0 ]'
# a card that takes no fan writes, with its fans on AUTO: end without error so launchd does not relaunch and wake it
curve 60; stop; : > "$T/log"; : > "$T/readonly"; "$T/guard" --curve < /dev/null > "$T/out" 2>&1; RC=$?
check "curva: tarjeta que no admite escribir, sale sin error" '[ "$RC" = 0 ] && [ "$(sets)" = 0 ]'
check "curva: sin permiso y en automatico no asusta con AUTO NO CONFIRMADO" '! grep -q "NO CONFIRMADO" "$T/out"'
: > "$T/stuck"; "$T/guard" --curve < /dev/null > "$T/out" 2>&1; RC=$?
check "curva: ventilador en manual que no se puede soltar, sale con error (reintenta)" '[ "$RC" != 0 ]'
check "curva: y entonces si avisa" 'grep -q "NO CONFIRMADO" "$T/out"'
rm -f "$T/readonly" "$T/stuck"
# the user's own curve: only a valid file that nobody else can write
printf '45:40 60:60\n' > "$T/curve"; chmod 644 "$T/curve"
curve 46; check "curva propia: a 46 al 40" 'last 40'
printf '45:50 60:60\n' > "$T/curve"; ticks 3; check "curva propia: al cambiar el fichero reescribe" 'last 50'; stop
for bad in '45:20' '60:50 50:60' '50:60 60:50' '70:40' '80:90' '50:35x' '' '50:35 51:35 52:35 53:35 54:35 55:35 56:35 57:35 58:35'; do
  printf '%s\n' "$bad" > "$T/curve"; curve 50; check "curva mala ($bad): la de siempre" 'last 35'; stop
done
printf '45:90\n' > "$T/curve"; chmod 666 "$T/curve"; curve 46; check "fichero que otros pueden escribir: la de siempre" '[ "$(sets)" = 0 ]'; stop
rm -f "$T/curve"; printf '45:90\n' > "$T/real"; ln -s "$T/real" "$T/curve"; curve 46; check "enlace simbolico: la de siempre" '[ "$(sets)" = 0 ]'; stop
rm -f "$T/curve" "$T/real"
# power limit and temperature target: only a valid root file changes them, and stopping puts the factory ones back
pl() { cat "$T/pl" 2>/dev/null || echo 130000; }
goal() { cat "$T/goal" 2>/dev/null || echo 83; }
writes() { grep -cE '^(power|goal)' "$T/log"; }
tune() { printf '%s\n' "$1" > "$T/power"; chmod 644 "$T/power"; }
rm -f "$T/pl" "$T/goal" "$T/state" "$T/power"
curve 40; check "potencia: sin fichero no se escribe nada" '[ "$(writes)" = 0 ] && [ ! -e "$T/state" ]'
tune 'power=115 temp=75'; ticks 3; check "potencia: aplica potencia y temperatura" '[ "$(pl)" = 115000 ] && [ "$(goal)" = 75 ]'
check "potencia: no reescribe lo que ya esta" 'ticks 9; [ "$(writes)" = 2 ]'
echo 130000 > "$T/pl"; ticks 9; check "potencia: si el valor se pierde (reposo), lo repone" '[ "$(pl)" = 115000 ]'
tune 'power=150'; ticks 3; check "potencia: hasta 150 W; temperatura de vuelta a fabrica" '[ "$(pl)" = 150000 ] && [ "$(goal)" = 83 ]'
rm -f "$T/power"; ticks 3; check "potencia: sin fichero vuelve a fabrica" '[ "$(pl)" = 130000 ] && [ "$(goal)" = 83 ] && [ ! -e "$T/state" ]'
tune 'power=120 temp=70'; ticks 3; stop; check "potencia: al parar el ayudante vuelve a fabrica" '[ "$(pl)" = 130000 ] && [ "$(goal)" = 83 ] && [ ! -e "$T/state" ]'
tune 'power=120 temp=70'; curve 40; pkill -9 -P "$G"; for i in {1..100}; do kill -0 "$G" 2>/dev/null || break; sleep 0.1; done; check "potencia: si el trabajador muere, fabrica" '[ "$(pl)" = 130000 ] && [ "$(goal)" = 83 ]'; stop
for bad in 'power=151' 'power=109' 'temp=88' 'temp=64' 'power=120 temp=99' 'power=120x' 'power=120 power=130' 'core=100' 'power=1200' ''; do
  rm -f "$T/log" "$T/state"; tune "$bad"; curve 40; check "potencia mala ($bad): nada" '[ "$(writes)" = 0 ]'; stop
done
tune 'power=120'; chmod 666 "$T/power"; curve 40; check "potencia: fichero que otros escriben, nada" '[ "$(writes)" = 0 ]'; stop
: > "$T/nopower"; tune 'power=120'; curve 50; check "potencia rechazada: los ventiladores siguen" 'alive && last 35'; stop; rm -f "$T/nopower" "$T/power" "$T/state"
echo "fan guard: $((n-fail))/$n"; [ "$fail" = 0 ]
