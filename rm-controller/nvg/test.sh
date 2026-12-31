#!/bin/bash
# nvg/test.sh: the NVML agent against a stand-in NVML; no GPU. Linux or macOS.
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; L="-ldl"; [ "$(uname -s)" = Darwin ] && L=""
$CC -std=c11 -Wall -Wextra -Werror -shared -fPIC "$H/fake_nvml.c" -o "$T/fake.so"
$CC -std=c11 -Wall -Wextra -Werror "$H/nvmetrics_nvml.c" -o "$T/agent" $L -lm
$CC -std=c11 -Wall -Wextra -Werror -shared -fPIC "$H/fake_nvapi.c" -o "$T/api.so"
export NVMETRICS_NVML="$T/fake.so" HOME="$T"
unset NVMETRICS_NVAPI
has() { case $1 in *"$2"*) ;; *) echo "FALTA $2 en: $1"; exit 1;; esac; }
one=$("$T/agent" watch 100 --control </dev/null | head -1)
for k in '"temp_gpu_c":59,' '"temp_mem_c":80,' '"temp_board_c":null' '"power_w":51.50' '"power_avg_w":48.24' '"power_limit_w":130.00' \
  '"clock_gpu_mhz":2500' '"clock_sm_mhz":null' '"clock_mem_mhz":10000' '"clock_video_mhz":1900' '"pstate":2' \
  '"util_gpu_pct":37' '"util_enc_pct":1' '"util_dec_pct":null' '"throttle_mask":1057' '"throttle":["idle","sw_thermal","reliability"]' \
  '"fan_rpm":[1210,1209]' '"fan_pct":30' '"pcie_gen":4' '"pcie_width":8' '"power_min_w":100' '"power_max_w":130' \
  '"temp_slowdown_c":89' '"temp_target_c":87' '"offset_gpu_min_mhz":-1000' '"offset_mem_max_mhz":6000' '"vram_total_mib":8192' '"vram_used_mib":1024'; do has "$one" "$k"; done
command -v python3 >/dev/null && printf '%s' "$one" | python3 -I -c 'import json,sys; json.load(sys.stdin)'
has "$(FAKE_NVML_STOPPED=1 "$T/agent" watch 100 </dev/null | head -1 || true)" '"fan_rpm":[]'
has "$(FAKE_NVML_NOFANRPM=1 "$T/agent" watch 100 </dev/null | head -1 || true)" '"fan_rpm":null'
has "$(FAKE_NVML_NOINSTANT=1 "$T/agent" watch 100 </dev/null | head -1 || true)" '"power_w":48.28'
# the driver runtime may write to stdout: only JSON may reach the app
has "$(FAKE_NVML_NOISY=1 "$T/agent" watch 100 --control </dev/null 2>/dev/null | head -1 | cut -c1-5)" '{"t":'
has "$one" '"voltage_mv":null'
has "$(NVMETRICS_NVAPI="$T/api.so" "$T/agent" watch 100 </dev/null | head -1 || true)" '"voltage_mv":925'
[ ! -e "$T/.nvmetrics-volt-guard" ] || { echo "quedo la marca de voltaje"; exit 1; }
: > "$T/.nvmetrics-volt-guard"   # a crash while loading leaves it: voltage stays off
has "$(NVMETRICS_NVAPI="$T/api.so" "$T/agent" watch 100 </dev/null 2>/dev/null | head -1 || true)" '"voltage_mv":null'
rm -f "$T/.nvmetrics-volt-guard"
# several samples, interval and boost commands accepted, ends when stdin closes
n=$( (printf 'boost auto\ninterval 500\n'; sleep 1.3) | "$T/agent" watch 500 --control 2>"$T/err" | wc -l)
[ "$n" -ge 2 ] || { echo "pocas muestras: $n"; exit 1; }
[ ! -s "$T/err" ] || { cat "$T/err"; exit 1; }
rc=0; NVMETRICS_NVML="$T/no.so" "$T/agent" watch 100 </dev/null >/dev/null 2>"$T/err" || rc=$?
[ "$rc" = 2 ] || { echo "sin NVML: rc=$rc"; exit 1; }
has "$(cat "$T/err")" "NVML"
rc=0; "$T/agent" eco status >/dev/null 2>&1 || rc=$?; [ "$rc" != 0 ] || { echo "eco deberia fallar"; exit 1; }
echo "nvg: OK"
