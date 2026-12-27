#!/bin/bash
# nvg/test_fan_guard.sh: the fan guard against a stand-in NVML; no GPU, nothing privileged.
set -uo pipefail
trap '' PIPE
H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; L="-ldl"; [ "$(uname -s)" = Darwin ] && L=""
$CC -std=c11 -Wall -Wextra -Werror -shared -fPIC "$H/fake_nvml_fan.c" -o "$T/fake.so" || exit 1
$CC -std=c11 -Wall -Wextra -Werror -DNVG_FAN_TEST -DHEARTBEAT_MS=1500 -DHANG_S=2 "$H/nvmetrics_fan_guard.c" -o "$T/guard" $L || exit 1
export NVMETRICS_NVML="$T/fake.so" FAKE_DIR="$T" FAKE_LOG="$T/log"
n=0; fail=0
start() { : > "$T/log"; rm -f "$T/hot" "$T/hang" "$T/setfail" "$T/in"; mkfifo "$T/in"; "$T/guard" < "$T/in" > "$T/out" 2>&1 & G=$!; exec 3> "$T/in"; sleep 0.4; }
say() { echo "$1" >&3; sleep 0.3; }
finish() { exec 3>&-; wait "$G"; RC=$?; }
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
start; say "set 50"; : > "$T/hang"; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do say ping 2>/dev/null; done; rm -f "$T/hang"; sleep 0.5; check "NVML colgada: se mata y AUTO" 'ends_auto'; finish
start; : > "$T/setfail"; say "set 50"; check "si un ventilador falla, AUTO en los dos" 'ends_auto'; finish
echo "fan guard: $((n-fail))/$n"; [ "$fail" = 0 ]
