#!/bin/sh
# udhcpc script of the measurement Wi-Fi link (see wifi-link.sh).
#
# On a lease on $interface:
#   - address with route metric $METRIC (its prefix route then loses to the
#     wired one when both links are in the same subnet),
#   - default route via the Wi-Fi gateway with metric $METRIC (wired stays
#     the default), plus the same in table $TABLE with a rule
#     "from <wifi address> lookup $TABLE": traffic bound to the Wi-Fi address
#     (iperf3 -B, owping -S, ...) leaves over Wi-Fi, traffic bound to the
#     interface (SO_BINDTODEVICE) already does,
#   - an ARP filter (nftables table arp wifi_link): the Wi-Fi interface answers
#     ARP only for its own address and the other interfaces not for it, the
#     arp_ignore=1 behaviour (sysctls are read-only in the add-on).
# DNS is not touched: the lease's name servers and the lease itself go to
# $RESOLV_FILE (resolv.conf format) and $LEASE_FILE (dhcpcd -U format) when
# set, for a client that measures on the link (SINDAN). The kernel can drop other interfaces' routes of the
# same prefix when an address is removed, so routes not on $interface are
# saved before an address change and put back after it.
. /etc/default/wifi-link
STATE=/run/wifi-link/lease
log() { echo "[wifi-link] $*"; }

save_routes() { ip -4 route show table main | grep -v " dev ${interface}\( \|$\)"; }
restore_routes() {
  printf '%s\n' "$1" | while read -r r; do
    [ -n "$r" ] && ip -4 route add $r 2>/dev/null
  done
}

drop_lease() {
  [ -f "$STATE" ] || return 0
  . "$STATE"
  saved=$(save_routes)
  ip -4 rule del from "$old_ip" lookup "$TABLE" 2>/dev/null
  ip -4 route flush table "$TABLE" 2>/dev/null
  nft delete table arp wifi_link 2>/dev/null
  ip -4 addr flush dev "$interface" 2>/dev/null
  restore_routes "$saved"
  rm -f "$STATE" ${RESOLV_FILE:+"$RESOLV_FILE"} ${LEASE_FILE:+"$LEASE_FILE"}
  log "released ${old_ip} on ${interface}"
}

arp_filter() {
  nft delete table arp wifi_link 2>/dev/null
  nft -f - <<EOF
table arp wifi_link {
  chain in {
    type filter hook input priority 0; policy accept;
    iifname "${interface}" arp operation request arp daddr ip != ${1} drop
    iifname != "${interface}" arp operation request arp daddr ip ${1} drop
  }
  chain out {
    type filter hook output priority 0; policy accept;
    oifname "${interface}" arp operation reply arp saddr ip != ${1} drop
  }
}
EOF
}

case "$1" in
  deconfig)
    drop_lease
    ;;
  bound|renew)
    if [ -f "$STATE" ]; then
      . "$STATE"
      if [ "$old_ip" != "$ip" ] || [ "$old_mask" != "$mask" ] || [ "$old_router" != "${router%% *}" ]; then
        drop_lease
      fi
    fi
    saved=$(save_routes)
    if [ ! -f "$STATE" ]; then
      ip -4 addr add "$ip/$mask" dev "$interface" metric "$METRIC"
    fi
    gw=${router%% *}
    if [ -n "$gw" ]; then
      ip -4 route replace default via "$gw" dev "$interface" metric "$METRIC"
      ip -4 route replace default via "$gw" dev "$interface" table "$TABLE"
    fi
    net=$(ip -4 route show dev "$interface" proto kernel | awk '{ print $1; exit }')
    [ -n "$net" ] && ip -4 route replace "$net" dev "$interface" src "$ip" table "$TABLE"
    ip -4 rule show | grep -q "from ${ip} lookup ${TABLE}" ||
      ip -4 rule add from "$ip" lookup "$TABLE" priority "$TABLE"
    arp_filter "$ip"
    restore_routes "$saved"
    printf 'old_ip=%s\nold_mask=%s\nold_router=%s\n' "$ip" "$mask" "$gw" > "$STATE"
    if [ -n "${RESOLV_FILE:-}" ]; then
      { for d in $dns; do echo "nameserver $d"; done
        [ -n "${domain:-}" ] && echo "search $domain"; } > "$RESOLV_FILE.tmp" &&
        mv -f "$RESOLV_FILE.tmp" "$RESOLV_FILE"
    fi
    if [ -n "${LEASE_FILE:-}" ]; then
      { echo "ip_address='$ip'"
        echo "subnet_cidr='$mask'"
        [ -n "${subnet:-}" ] && echo "subnet_mask='$subnet'"
        [ -n "$gw" ] && echo "routers='$router'"
        [ -n "${dns:-}" ] && echo "domain_name_servers='$dns'"
        [ -n "${domain:-}" ] && echo "domain_name='$domain'"
        [ -n "${lease:-}" ] && echo "dhcp_lease_time='$lease'"
        [ -n "${serverid:-}" ] && echo "dhcp_server_identifier='$serverid'"
      } > "$LEASE_FILE.tmp" && mv -f "$LEASE_FILE.tmp" "$LEASE_FILE"
    fi
    log "$1: ${ip}/${mask} via ${gw:-none} on ${interface} (lease ${lease:-?}s, server ${serverid:-?}, dns ${dns:-none}; host DNS unchanged)"
    ;;
  leasefail|nak)
    log "$1 on ${interface}${message:+: $message}"
    ;;
esac
exit 0
