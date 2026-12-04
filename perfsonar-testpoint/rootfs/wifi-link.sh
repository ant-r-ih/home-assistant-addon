#!/usr/bin/env bash
# Measurement Wi-Fi link (supervisord program "wifi-link").
#
# Associates a Wi-Fi interface with a WPA network (EAP-TLS, PEAP or PSK) for
# measurements over Wi-Fi, without ever taking the host's default route away
# from the wired link. Home Assistant OS cannot do this itself: its
# wpa_supplicant is built without EAP, so the supplicant and the DHCP client
# run here, and the interface is released from the host's NetworkManager
# (over the host D-Bus, host_dbus) for as long as this program runs.
#
# Addresses and routes are set by wifi-link-udhcpc.sh: default route with a
# high metric (wired stays preferred), a policy rule so traffic sourced from
# the Wi-Fi address leaves over Wi-Fi, and an ARP filter for when both links
# are in the same subnet. On stop everything is undone and the interface is
# handed back to NetworkManager.
#
# Settings come from /etc/default/wifi-link and the supplicant configuration
# from /etc/wifi-link/wpa_supplicant.conf, both written by wifi-link-config.sh.
#
# The perfSONAR Testpoint and SINDAN Client add-ons have this same link: only
# the add-on that released the interface hands it back (marker in its own
# /data), so one with the link off never takes it from the other.
set -u
. /etc/default/wifi-link

log() { echo "[wifi-link] $*"; }

NM=org.freedesktop.NetworkManager
nm_device() {
  dbus-send --system --print-reply --dest="$NM" /org/freedesktop/NetworkManager \
    "$NM.GetDeviceByIpIface" string:"$IFACE" 2>/dev/null |
    awk '/object path/ { gsub(/"/, "", $3); print $3 }'
}
# nm_managed: prints true/false; nm_set_managed true|false
nm_managed() {
  local dev; dev=$(nm_device) || return 1
  [ -n "$dev" ] || return 1
  dbus-send --system --print-reply --dest="$NM" "$dev" \
    org.freedesktop.DBus.Properties.Get string:"$NM.Device" string:Managed 2>/dev/null |
    awk '/boolean/ { print $3 }'
}
nm_set_managed() {
  local dev; dev=$(nm_device)
  [ -n "$dev" ] || return 1
  dbus-send --system --print-reply --dest="$NM" "$dev" \
    org.freedesktop.DBus.Properties.Set string:"$NM.Device" string:Managed \
    variant:boolean:"$1" >/dev/null 2>&1
}

# Marker: this add-on released the interface and has not handed it back.
RELEASED=/data/wifi-link.released

if [ "${WIFI_LINK:-false}" != "true" ]; then
  # Hand the interface back in case an earlier run of this add-on could not.
  if [ -f "$RELEASED" ]; then
    [ "$(nm_managed 2>/dev/null)" = "false" ] && nm_set_managed true &&
      log "returned ${IFACE} to NetworkManager"
    rm -f "$RELEASED"
  fi
  log "disabled (wifi_link: false)"
  exit 0
fi
if [ ! -s /etc/wifi-link/wpa_supplicant.conf ]; then
  log "no supplicant configuration (see the add-on log for the option error); not started"
  exit 0
fi

RUN=/run/wifi-link
install -d -m 700 "$RUN"
WPA_PID="" DHCP_PID=""

cleanup() {
  trap - TERM INT EXIT
  log "stopping"
  [ -n "$DHCP_PID" ] && kill "$DHCP_PID" 2>/dev/null
  [ -n "$WPA_PID" ] && kill "$WPA_PID" 2>/dev/null
  wait 2>/dev/null
  interface="$IFACE" /usr/local/bin/wifi-link-udhcpc.sh deconfig
  if nm_set_managed true; then
    rm -f "$RELEASED"
    log "returned ${IFACE} to NetworkManager"
  else
    log "could not return ${IFACE} to NetworkManager (it stays unmanaged until the host restarts)"
  fi
  exit "${1:-0}"
}
trap 'cleanup 0' TERM INT
trap 'cleanup 1' EXIT

if nm_set_managed false; then
  echo "${IFACE}" > "$RELEASED"
  log "released ${IFACE} from NetworkManager"
else
  log "warning: could not release ${IFACE} from NetworkManager (host_dbus?); its supplicant may interfere"
fi
sleep 2

log "associating ${IFACE} with '${SSID}' (${SECURITY:-EAP-TLS}); metric ${METRIC}, table ${TABLE}"
wpa_supplicant -i "$IFACE" -D nl80211 -c /etc/wifi-link/wpa_supplicant.conf &
WPA_PID=$!
udhcpc -f -i "$IFACE" -s /usr/local/bin/wifi-link-udhcpc.sh -t 5 -T 3 -A 10 -x hostname:"$(hostname)" &
DHCP_PID=$!

# Watch the two daemons (supervisord restarts this program when one dies),
# and keep the interface away from NetworkManager should it take it back.
while sleep 30; do
  kill -0 "$WPA_PID" 2>/dev/null || { log "wpa_supplicant exited"; cleanup 1; }
  kill -0 "$DHCP_PID" 2>/dev/null || { log "udhcpc exited"; cleanup 1; }
  if [ "$(nm_managed 2>/dev/null)" = "true" ]; then
    log "NetworkManager manages ${IFACE} again; releasing it"
    nm_set_managed false
  fi
done
