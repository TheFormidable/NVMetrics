#!/bin/bash
# nvg/test_tune.sh: nvmetrics_tune against a stand-in NVML; no GPU.
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; L="-ldl"; [ "$(uname -s)" = Darwin ] && L=""
$CC -std=c11 -Wall -Wextra -Werror -shared -fPIC "$H/fake_nvml_tune.c" -o "$T/fake.so"
$CC -std=c11 -Wall -Wextra -Werror "$H/nvmetrics_tune.c" -o "$T/tune" $L
export NVMETRICS_NVML="$T/fake.so"
ok() { out=$("$T/tune" "${@:2}" 2>&1) || { echo "FALLA (${*:2}): $out"; exit 1; }; case $out in *"$1"*) ;; *) echo "FALLA (${*:2}): falta $1 en $out"; exit 1;; esac; }
no() { if out=$("$T/tune" "$@" 2>&1); then echo "FALLA: acepta $*"; exit 1; fi; case $out in *"W "*) echo "FALLA: $* escribe"; exit 1;; esac; }
ok "W power 140000" power 140; no power 109; no power 151; no power 14x
ok "W temp 5 75" temp 75; no temp 64; no temp 88
ok "W offset 2 500" offsets 100 500; no offsets 201 0; no offsets -501 0; no offsets 0 1001
ok "W lock 210 2400" lock 210 2400; no lock 100 2400; no lock 2400 2000; no lock 210 4000
ok "W unlock" reset; ok "potencia: 110..150 W" show; no; no power
echo "tune: OK"
