#!/usr/bin/env bash
# Runs ../fan against a fake acer-wmi device, so the real fans are never touched.
# Usage: bash tests/fan_test.sh
set -uo pipefail
fan=$(cd "$(dirname "$0")/.." && pwd)/fan
dev=$(mktemp -d)
trap 'rm -rf "$dev"' EXIT
mkdir -p "$dev/nitro_sense" "$dev/hwmon/hwmon7"
echo 0,0 > "$dev/nitro_sense/fan_speed"
printf '%s\n' 1916 > "$dev/hwmon/hwmon7/fan1_input"
printf '%s\n' 1893 > "$dev/hwmon/hwmon7/fan2_input"
printf '%s\n' 56400 > "$dev/hwmon/hwmon7/temp1_input"
printf '%s\n' 0 > "$dev/hwmon/hwmon7/temp2_input"
printf '%s\n' 43000 > "$dev/hwmon/hwmon7/temp3_input"
echo performance > "$dev/platform_profile"
# A fake NVIDIA dGPU (display class) and its audio function (not a GPU).
mkdir -p "$dev/pci/0000:01:00.0/power" "$dev/pci/0000:01:00.1/power"
echo 0x10de > "$dev/pci/0000:01:00.0/vendor"; echo 0x030000 > "$dev/pci/0000:01:00.0/class"
echo 0x10de > "$dev/pci/0000:01:00.1/vendor"; echo 0x040300 > "$dev/pci/0000:01:00.1/class"
echo active > "$dev/pci/0000:01:00.1/power/runtime_status"
echo suspended > "$dev/pci/0000:01:00.0/power/runtime_status"

export FAN_SYSFS=$dev FAN_PROFILE=$dev/platform_profile FAN_PCI=$dev/pci FAN_QUIET=1
fails=0
check() { # check <name> <expected> <actual>
  if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: wanted [$2] got [$3]"; fails=$((fails + 1)); fi
}
written() { cat "$dev/nitro_sense/fan_speed"; }

check "json auto" '{"ok":true,"mode":"auto","profile":"turbo","cpu":0,"gpu":0,"cpuRpm":1916,"gpuRpm":1893,"cpuTemp":56,"gpuTemp":0,"sysTemp":43,"gpuAsleep":true}' "$("$fan" --json)"
"$fan" --json | python3 -I -c 'import json,sys; json.loads(sys.stdin.read())' && check "json parses" 0 0 || check "json parses" 0 1

"$fan" max >/dev/null;    check "max writes 100,100" 100,100 "$(written)"
check "json max mode" max "$("$fan" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["mode"])')"
"$fan" 60 >/dev/null;     check "one number sets both" 60,60 "$(written)"
"$fan" 070 0 >/dev/null;  check "leading zero, gpu auto" 70,0 "$(written)"
check "custom status line" "fans custom (cpu 70%, gpu auto)" "$("$fan" | grep '^fans')"
"$fan" auto >/dev/null;   check "auto writes 0,0" 0,0 "$(written)"

for bad in 101 -5 abc 5.5 "" "60 60 60"; do
  echo 33,33 > "$dev/nitro_sense/fan_speed"
  # shellcheck disable=SC2086 # the multi-arg case needs splitting
  if [[ -z $bad ]]; then "$fan" "" >/dev/null 2>&1; else "$fan" $bad >/dev/null 2>&1; fi
  rc=$?
  if [[ -z $bad ]]; then
    check "empty arg is just status" 0 "$rc"
  else
    check "rejects '$bad'" 1 "$rc"
  fi
  check "'$bad' wrote nothing" 33,33 "$(written)"
done

chmod a-w "$dev/nitro_sense/fan_speed"
if [[ $(id -u) != 0 ]]; then
  "$fan" max >/dev/null 2>&1; check "unwritable fails" 1 $?
  msg=$("$fan" max 2>&1)
  check "unwritable message names the group" yes "$([[ $msg == *linuwu_sense* ]] && echo yes)"
fi
chmod u+w "$dev/nitro_sense/fan_speed"

# Power modes: Acer's names in, the kernel's platform-profile names out.
profiled() { cat "$dev/platform_profile"; }
check "mode reads turbo" turbo "$("$fan" mode)"
check "status shows the mode" "mode turbo" "$("$fan" | head -1)"
"$fan" mode eco >/dev/null;         check "eco writes low-power" low-power "$(profiled)"
"$fan" mode quiet >/dev/null;       check "quiet writes quiet" quiet "$(profiled)"
"$fan" mode balanced >/dev/null;    check "balanced writes balanced" balanced "$(profiled)"
"$fan" mode performance >/dev/null; check "performance writes balanced-performance" balanced-performance "$(profiled)"
check "json performance" performance "$("$fan" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["profile"])')"
check "mode set prints the new mode" turbo "$("$fan" mode turbo)"
check "turbo writes performance" performance "$(profiled)"

for bad in warp "" @ Turbo; do
  "$fan" mode "$bad" >/dev/null 2>&1; check "mode rejects '$bad'" 1 $?
  check "mode '$bad' wrote nothing" performance "$(profiled)"
done
"$fan" mode eco quiet >/dev/null 2>&1; check "mode rejects two names" 1 $?

echo custom > "$dev/platform_profile"
check "unknown kernel mode is empty" "" "$("$fan" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["profile"])')"
"$fan" mode >/dev/null 2>&1; check "unknown kernel mode fails to read" 1 $?
echo performance > "$dev/platform_profile"

chmod a-w "$dev/platform_profile"
if [[ $(id -u) != 0 ]]; then
  msg=$("$fan" mode eco 2>&1); rc=$?
  check "unwritable mode fails" 1 "$rc"
  check "unwritable mode points at the fix" yes "$([[ $msg == *"fan --help"* ]] && echo yes)"
  check "help has the fix" yes "$("$fan" --help | grep -q 'tmpfiles.d/turbine.conf' && echo yes)"
fi
chmod u+w "$dev/platform_profile"

FAN_PROFILE=$dev/nope "$fan" mode eco >/dev/null 2>&1; check "no platform profile fails" 1 $?
check "no platform profile json is empty" "" "$(FAN_PROFILE=$dev/nope "$fan" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["profile"])')"

FAN_SYSFS=$dev/missing "$fan" --json >/dev/null 2>&1; check "no driver fails" 1 $?
check "no driver json" false "$(FAN_SYSFS=$dev/missing "$fan" --json 2>/dev/null | python3 -I -c 'import json,sys; print(str(json.load(sys.stdin)["ok"]).lower())')"

# Sleep comes from the kernel's runtime PM state, not from the temperature.
asleep() { "$fan" --json | python3 -I -c 'import json,sys; print(str(json.load(sys.stdin)["gpuAsleep"]).lower())'; }
echo active > "$dev/pci/0000:01:00.0/power/runtime_status"
check "awake dGPU reading 0 is not asleep" false "$(asleep)"
check "awake dGPU text shows a temperature" "0°C" "$("$fan" | awk '/^  gpu/{print $NF}')"
printf '%s\n' 61000 > "$dev/hwmon/hwmon7/temp2_input"
echo suspended > "$dev/pci/0000:01:00.0/power/runtime_status"
check "suspended dGPU is asleep" true "$(asleep)"
check "suspended dGPU text says asleep" asleep "$("$fan" | awk '/^  gpu/{print $NF}')"
check "no dGPU, warm sensor is awake" false "$(FAN_PCI=$dev/nope asleep)"
printf '%s\n' 0 > "$dev/hwmon/hwmon7/temp2_input"
check "no dGPU, sensor at 0 is asleep" true "$(FAN_PCI=$dev/nope asleep)"

rm "$dev/hwmon/hwmon7/fan1_input"
check "missing sensor is -1, not 0" -1 "$("$fan" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["cpuRpm"])')"

(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
