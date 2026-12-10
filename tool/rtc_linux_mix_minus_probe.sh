#!/usr/bin/env bash
# Run inside an isolated Arch build container; requires pipewire-pulse,
# wireplumber, libpulse headers and a private D-Bus session.
set -euo pipefail
test "${SEND_RTC_DISPOSABLE_AUDIO_PROBE:-}" = yes
: "${PUB_CACHE:?Use the development package cache}"
scratch=$(mktemp -d)
export XDG_RUNTIME_DIR="$scratch"
chmod 700 "$scratch"
export PULSE_SERVER="unix:$scratch/pulse/native"

plugin="$PUB_CACHE/hosted/pub.dev/flutter_webrtc-1.6.2+hotfix.4"
c++ -std=c++17 -include cstdint -DHAVE_LIBPULSE \
  -I"$plugin/common/cpp/include" -I"$plugin/third_party/libwebrtc/include" \
  linux/runner/share_audio_loopback.cc tool/rtc_linux_mix_minus_probe.cc \
  -o "$scratch/mix-probe" -lpulse -lpulse-simple -pthread

dbus-run-session -- bash -euc '
  pipewire >/dev/null 2>&1 & pw=$!
  wireplumber >/dev/null 2>&1 & wp=$!
  pipewire-pulse >/dev/null 2>&1 & pulse=$!
  player=""
  trap '\''kill "$wp" "$pulse" "$pw" ${player:+"$player"} 2>/dev/null || true'\'' EXIT
  for _ in {1..50}; do
    if pactl info >/dev/null 2>&1; then break; fi
    sleep .1
  done
  pactl load-module module-null-sink sink_name=send_probe >/dev/null
  pactl load-module module-null-sink sink_name=send_headphones >/dev/null
  pactl set-default-sink send_probe
  # Browser audio may be explicitly routed to another output. The other
  # stream starts after capture and uses the non-default sink.
  (sleep .4; PULSE_SINK=send_headphones "$1" play) & player=$!
  "$1"
  wait "$player"
' bash "$scratch/mix-probe"
