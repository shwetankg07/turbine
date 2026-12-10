#!/usr/bin/env bash
# fan: Acer Predator fan and power-mode control through the Linuwu-Sense driver.
#
#   fan                 power mode, fan speeds and temperatures
#   fan --json          the same as one JSON line (the Turbine bar plugin reads this)
#   fan auto            the firmware's own fan curve
#   fan max             both fans flat out
#   fan <cpu> [<gpu>]   fixed speeds in percent, 0 to 100. One number sets both fans,
#                       and 0 leaves that fan on its automatic curve.
#   fan mode            the power mode
#   fan mode <name>     eco, quiet, balanced, performance or turbo. On battery the driver
#                       takes only eco and balanced, and eco and quiet put the fans on auto.
#
# Fan writes need the linuwu_sense group (the driver's tmpfiles rule makes fan_speed
# group-writable), so there is no sudo. The power mode is a root-only kernel file;
# give it the same group once with:
#   echo 'z /sys/firmware/acpi/platform_profile 0664 root linuwu_sense' | sudo tee /etc/tmpfiles.d/turbine.conf
#   sudo systemd-tmpfiles --create /etc/tmpfiles.d/turbine.conf
#
# FAN_SYSFS, FAN_PROFILE and FAN_PCI point it at a fake device for the tests, and FAN_QUIET=1
# skips telling the bar, for when the bar itself is asking.
set -uo pipefail

dev=${FAN_SYSFS:-/sys/devices/platform/acer-wmi}
prof=${FAN_PROFILE:-/sys/firmware/acpi/platform_profile}
pci=${FAN_PCI:-/sys/bus/pci/devices}
ctl=
for d in predator_sense nitro_sense; do
  [[ -e $dev/$d/fan_speed ]] && { ctl=$dev/$d/fan_speed; break; }
done
hw=
for d in "$dev"/hwmon/hwmon*; do
  [[ -e $d/fan1_input ]] && { hw=$d; break; }
done

die() { echo "fan: $*" >&2; exit 1; }

# A reading the machine doesn't give comes back as -1, never as a fake zero.
num() {
  local v
  v=$(cat "$1" 2>/dev/null) && [[ $v =~ ^-?[0-9]+$ ]] && echo "$v" || echo -1
}

# hwmon temperatures are millidegrees; 0 means the sensor is off.
temp() {
  local v
  v=$(num "$1")
  (( v > 0 )) && echo $(( (v + 500) / 1000 )) || echo "$v"
}

# The NVIDIA dGPU is asleep when the kernel has runtime-suspended it. A machine
# without one falls back to its temperature sensor reading 0.
gpu_asleep() {
  local d
  for d in "$pci"/*; do
    [[ $(cat "$d/vendor" 2>/dev/null) == 0x10de && $(cat "$d/class" 2>/dev/null) == 0x03* ]] || continue
    [[ $(cat "$d/power/runtime_status" 2>/dev/null) == suspended ]] && echo true || echo false
    return
  done
  (( $1 == 0 )) && echo true || echo false
}

share() { (( $1 == 0 )) && echo auto || echo "$1%"; }

# Acer's mode names, in order, and the kernel platform-profile name behind each one.
power_modes="eco quiet balanced performance turbo"
kname() {
  case $1 in
    eco) echo low-power ;;
    quiet | balanced) echo "$1" ;;
    performance) echo balanced-performance ;;
    turbo) echo performance ;;
    *) return 1 ;;
  esac
}

# The power mode in Acer's words, or nothing when the kernel reports one we don't know.
profile() {
  local v n
  v=$(cat "$prof" 2>/dev/null) || return 0
  for n in $power_modes; do
    [[ $(kname "$n") == "$v" ]] && { echo "$n"; return; }
  done
}

status() {
  if [[ -z $ctl ]]; then
    [[ $1 == json ]] && echo '{"ok":false,"error":"Linuwu-Sense is not loaded, so there are no fans to read"}'
    die "Linuwu-Sense is not loaded, so there are no fans to read"
  fi

  local c=-1 g=-1 mode=custom
  IFS=, read -r c g < "$ctl"
  [[ $c =~ ^[0-9]+$ ]] || c=-1
  [[ $g =~ ^[0-9]+$ ]] || g=-1
  [[ $c == 0 && $g == 0 ]] && mode=auto
  [[ $c == 100 && $g == 100 ]] && mode=max

  local cr gr ct gt st p asleep
  cr=$(num "$hw/fan1_input"); gr=$(num "$hw/fan2_input")
  ct=$(temp "$hw/temp1_input"); gt=$(temp "$hw/temp2_input"); st=$(temp "$hw/temp3_input")
  p=$(profile); asleep=$(gpu_asleep "$gt")

  if [[ $1 == json ]]; then
    # p only ever holds one of the fixed names above, so it is safe inside the quotes.
    printf '{"ok":true,"mode":"%s","profile":"%s","cpu":%d,"gpu":%d,"cpuRpm":%d,"gpuRpm":%d,"cpuTemp":%d,"gpuTemp":%d,"sysTemp":%d,"gpuAsleep":%s}\n' \
      "$mode" "$p" "$c" "$g" "$cr" "$gr" "$ct" "$gt" "$st" "$asleep"
    return
  fi

  local pct="" gpunote="${gt}°C"
  [[ $mode == custom ]] && pct=" (cpu $(share "$c"), gpu $(share "$g"))"
  [[ $asleep == true ]] && gpunote="asleep"
  [[ -n $p ]] && printf 'mode %s\n' "$p"
  printf 'fans %s%s\n' "$mode" "$pct"
  printf '  cpu  %5s rpm  %s°C\n' "$cr" "$ct"
  printf '  gpu  %5s rpm  %s\n' "$gr" "$gpunote"
  printf '  sys             %s°C\n' "$st"
}

setspeed() {
  [[ -n $ctl ]] || die "Linuwu-Sense is not loaded, so there are no fans to control"
  [[ -w $ctl ]] || die "can't write $ctl: you need the linuwu_sense group (log out and back in after joining it)"
  { printf '%s,%s\n' "$1" "$2" > "$ctl"; } 2>/dev/null || die "the driver refused $1,$2"
  [[ -n ${FAN_QUIET:-} ]] || omarchy-shell -q shwetankg07.turbine refresh
}

setprofile() {
  local k
  k=$(kname "$1") || die "the modes are eco, quiet, balanced, performance and turbo, not '$1'"
  [[ -e $prof ]] || die "the kernel has no platform profile, so there are no power modes"
  [[ -w $prof ]] || die "can't write $prof yet: 'fan --help' has the one-time fix"
  { printf '%s\n' "$k" > "$prof"; } 2>/dev/null || die "the driver refused $1 (on battery it takes only eco and balanced)"
  [[ -n ${FAN_QUIET:-} ]] || omarchy-shell -q shwetankg07.turbine refresh
}

pct() {
  [[ $1 =~ ^[0-9]{1,3}$ ]] && (( 10#$1 <= 100 )) || die "speeds are whole percentages from 0 to 100, not '$1'"
  echo $(( 10#$1 ))
}

case ${1:-} in
  "") status text ;;
  --json) status json ;;
  -h | --help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" ;;
  auto) (( $# == 1 )) || die "usage: fan auto"; setspeed 0 0 && status text ;;
  max) (( $# == 1 )) || die "usage: fan max"; setspeed 100 100 && status text ;;
  mode)
    (( $# <= 2 )) || die "usage: fan mode [eco | quiet | balanced | performance | turbo]"
    (( $# == 2 )) && { setprofile "$2" || exit 1; }
    p=$(profile)
    [[ -n $p ]] || die "can't read a known power mode from $prof"
    echo "$p"
    ;;
  *)
    (( $# <= 2 )) || die "usage: fan [auto | max | <cpu> [<gpu>] | mode [<name>] | --json]"
    c=$(pct "$1") || exit 1
    g=$(pct "${2:-$1}") || exit 1
    setspeed "$c" "$g" && status text
    ;;
esac
