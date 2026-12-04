#!/usr/bin/env bash
# Measurement Wi-Fi link: settings from the add-on options.
#
# Shared by the perfSONAR Testpoint and SINDAN Client add-ons (keep the copies
# identical). Reads /data/options.json (wifi_link*), writes
# /etc/default/wifi-link and /etc/wifi-link/wpa_supplicant.conf for
# wifi-link.sh, and logs one line. Exit 0 always: a bad option disables the
# link with a log line, it does not stop the add-on.
OPTIONS_FILE="${OPTIONS_FILE:-/data/options.json}"
log() { echo "[wifi-link] $*"; }
get_opt() {
  local val
  val="$(jq -r "${1} // empty" "${OPTIONS_FILE}" 2>/dev/null || true)"
  if [ -z "${val}" ]; then echo "${2}"; else echo "${val}"; fi
}

# Settings for the supervisord program "wifi-link". The CA certificate, the
# client certificate and the key are each given as PEM pasted into the option
# (line breaks lost in the one-line form are restored by pem-normalize.py).
# They are written to /etc/wifi-link (root only, in the container), as is the
# supplicant configuration with the key password. Other values with a double quote or a newline cannot be written
# into wpa_supplicant.conf and disable the link.
# Options: the main ones (wifi_link, wifi_link_security, wifi_link_ssid) and
# one section per method (wifi_link_eap_tls, wifi_link_peap, wifi_link_psk)
# plus wifi_link_advanced. Only the section of the selected method is read.
# The older flat options (wifi_link_identity, ..., wifi_link_eap) are still
# read when a section field is empty.
# opt2 <section path> <flat path> <default>
opt2() {
  local v
  v="$(get_opt "$1" '')"
  [ -n "$v" ] || v="$(get_opt "$2" "$3")"
  echo "$v"
}
WIFI_LINK="$(get_opt '.wifi_link' 'false')"
WL_SSID="$(get_opt '.wifi_link_ssid' '')"
WL_SEC="$(get_opt '.wifi_link_security' '')"
if [ -z "${WL_SEC}" ]; then
  case "$(get_opt '.wifi_link_eap' 'TLS')" in
    PEAP) WL_SEC=PEAP ;;
    *) WL_SEC=EAP-TLS ;;
  esac
fi
WL_IFACE="$(opt2 '.wifi_link_advanced.interface' '.wifi_link_interface' 'wlan0')"
WL_METRIC="$(opt2 '.wifi_link_advanced.metric' '.wifi_link_metric' '600')"
WL_TABLE="$(opt2 '.wifi_link_advanced.table' '.wifi_link_table' '600')"
WL_IDENTITY="" WL_ANON="" WL_PASSWORD="" WL_CA="" WL_CERT="" WL_KEY="" WL_KEYPW="" WL_DOMAIN=""
case "${WL_SEC}" in
  EAP-TLS)
    WL_IDENTITY="$(opt2 '.wifi_link_eap_tls.identity' '.wifi_link_identity' '')"
    WL_CA="$(opt2 '.wifi_link_eap_tls.ca_cert' '.wifi_link_ca_cert' '')"
    WL_CERT="$(opt2 '.wifi_link_eap_tls.client_cert' '.wifi_link_client_cert' '')"
    WL_KEY="$(opt2 '.wifi_link_eap_tls.private_key' '.wifi_link_private_key' '')"
    WL_KEYPW="$(opt2 '.wifi_link_eap_tls.private_key_password' '.wifi_link_private_key_password' '')"
    WL_DOMAIN="$(opt2 '.wifi_link_eap_tls.domain_suffix_match' '.wifi_link_domain_suffix_match' '')"
    WL_IGNORED="PEAP and PSK settings" ;;
  PEAP)
    WL_IDENTITY="$(opt2 '.wifi_link_peap.identity' '.wifi_link_identity' '')"
    WL_ANON="$(opt2 '.wifi_link_peap.anonymous_identity' '.wifi_link_anonymous_identity' '')"
    WL_PASSWORD="$(opt2 '.wifi_link_peap.password' '.wifi_link_password' '')"
    WL_CA="$(opt2 '.wifi_link_peap.ca_cert' '.wifi_link_ca_cert' '')"
    WL_DOMAIN="$(opt2 '.wifi_link_peap.domain_suffix_match' '.wifi_link_domain_suffix_match' '')"
    WL_IGNORED="EAP-TLS and PSK settings" ;;
  PSK)
    WL_PASSWORD="$(opt2 '.wifi_link_psk.passphrase' '.wifi_link_password' '')"
    WL_IGNORED="EAP-TLS and PEAP settings" ;;
esac
{
  printf 'WIFI_LINK=%q\n' "${WIFI_LINK}"
  printf 'IFACE=%q\n' "${WL_IFACE}"
  printf 'SSID=%q\n' "${WL_SSID}"
  printf 'SECURITY=%q\n' "${WL_SEC}"
  printf 'METRIC=%q\n' "${WL_METRIC}"
  printf 'TABLE=%q\n' "${WL_TABLE}"
  # DNS servers and the DHCPv4 lease of the link, for a client that measures
  # on it (SINDAN: NAMESERVERS_FILE, DHCP4_LEASE_FILE). Written by
  # wifi-link-udhcpc.sh, removed when the lease ends.
  printf 'RESOLV_FILE=%q\n' /run/wifi-link/resolv.conf
  printf 'LEASE_FILE=%q\n' /run/wifi-link/dhcp4.lease
} > /etc/default/wifi-link
install -d -m 700 /etc/wifi-link
rm -f /etc/wifi-link/wpa_supplicant.conf /etc/wifi-link/*.pem

# wl_material <var> <option> <value> <name>: sets <var> to the PEM file for
# wpa_supplicant, or wl_err on a problem. The PEM in the value is written to
# /etc/wifi-link/<name>.pem.
wl_material() {
  local var="$1" opt="$2" val="$3" name="$4" out rc
  printf -v "$var" '%s' ""
  case "$val" in
    *-----BEGIN*)
      out="/etc/wifi-link/${name}.pem"
      ( umask 077; printf '%s' "$val" | python3 /usr/local/bin/pem-normalize.py > "$out" )
      rc=$?
      case "$rc" in
        0) printf -v "$var" '%s' "$out" ;;
        2) wl_err="${opt}: PEM with header lines lost its line breaks (use PKCS#8, or paste in YAML mode)" ;;
        *) wl_err="${opt}: not a valid PEM block" ;;
      esac
      ;;
    *)
      wl_err="${opt}: not PEM (paste the file from -----BEGIN to -----END)"
      ;;
  esac
}

if [ "${WIFI_LINK}" = "true" ]; then
  wl_err=""
  nl=$'\n'
  for v in "${WL_SSID}" "${WL_IDENTITY}" "${WL_ANON}" "${WL_PASSWORD}" "${WL_KEYPW}" "${WL_DOMAIN}"; do
    case "$v" in *\"*|*"${nl}"*) wl_err="a value contains a double quote or a newline" ;; esac
  done
  # EAP-TLS: client certificate and key. PEAP (MSCHAPv2, e.g. eduroam):
  # password; the server is checked against the CA and its name, since the
  # TLS tunnel is all that protects the password. PSK (WPA2-Personal): the
  # passphrase in wifi_link_password.
  case "${WL_SEC}" in
    PSK)
      if [ -z "${WL_SSID}" ] || [ -z "${WL_PASSWORD}" ]; then
        wl_err="PSK: SSID and the passphrase (PSK settings) are required"
      elif ! printf '%s' "${WL_PASSWORD}" | grep -Eq '^[0-9A-Fa-f]{64}$' &&
           { [ "${#WL_PASSWORD}" -lt 8 ] || [ "${#WL_PASSWORD}" -gt 63 ]; }; then
        wl_err="PSK: the passphrase must be 8-63 characters (or 64 hex digits)"
      fi ;;
    EAP-TLS)
      if [ -z "${WL_SSID}" ] || [ -z "${WL_IDENTITY}" ] || [ -z "${WL_CA}" ] || [ -z "${WL_CERT}" ] || [ -z "${WL_KEY}" ]; then
        wl_err="EAP-TLS: SSID and, in EAP-TLS settings, identity, CA certificate, client certificate and private key are required"
      fi ;;
    PEAP)
      if [ -z "${WL_SSID}" ] || [ -z "${WL_IDENTITY}" ] || [ -z "${WL_PASSWORD}" ] || [ -z "${WL_CA}" ] || [ -z "${WL_DOMAIN}" ]; then
        wl_err="PEAP: SSID and, in PEAP settings, user name, password, CA certificate and RADIUS server name are required"
      fi ;;
    *) wl_err="wifi_link_security must be EAP-TLS, PEAP or PSK" ;;
  esac
  WL_CA_PATH="" WL_CERT_PATH="" WL_KEY_PATH=""
  if [ -z "${wl_err}" ] && [ "${WL_SEC}" != "PSK" ]; then
    wl_material WL_CA_PATH wifi_link_ca_cert "${WL_CA}" ca
    if [ "${WL_SEC}" = "EAP-TLS" ]; then
      wl_material WL_CERT_PATH wifi_link_client_cert "${WL_CERT}" client
      wl_material WL_KEY_PATH wifi_link_private_key "${WL_KEY}" key
    fi
  fi
  for v in "${WL_CA_PATH:-}" "${WL_CERT_PATH:-}" "${WL_KEY_PATH:-}"; do
    case "$v" in *\"*|*"${nl}"*) wl_err="a certificate path contains a double quote or a newline" ;; esac
  done
  if [ -n "${wl_err}" ]; then
    log "wifi_link: ${wl_err}; link not started"
  else
    ( umask 077; {
        echo "ctrl_interface=/run/wifi-link/ctrl"
        echo "network={"
        echo "    ssid=\"${WL_SSID}\""
        if [ "${WL_SEC}" = "PSK" ]; then
          echo "    key_mgmt=WPA-PSK"
          if printf '%s' "${WL_PASSWORD}" | grep -Eq '^[0-9A-Fa-f]{64}$'; then
            echo "    psk=${WL_PASSWORD}"
          else
            echo "    psk=\"${WL_PASSWORD}\""
          fi
        else
          echo "    key_mgmt=WPA-EAP"
          if [ "${WL_SEC}" = "EAP-TLS" ]; then echo "    eap=TLS"; else echo "    eap=PEAP"; fi
          echo "    identity=\"${WL_IDENTITY}\""
          if [ -n "${WL_ANON}" ]; then echo "    anonymous_identity=\"${WL_ANON}\""; fi
          echo "    ca_cert=\"${WL_CA_PATH}\""
          if [ "${WL_SEC}" = "EAP-TLS" ]; then
            echo "    client_cert=\"${WL_CERT_PATH}\""
            echo "    private_key=\"${WL_KEY_PATH}\""
            if [ -n "${WL_KEYPW}" ]; then echo "    private_key_passwd=\"${WL_KEYPW}\""; fi
          else
            echo "    password=\"${WL_PASSWORD}\""
            echo "    phase2=\"auth=MSCHAPV2\""
          fi
          if [ -n "${WL_DOMAIN}" ]; then echo "    domain_suffix_match=\"${WL_DOMAIN}\""; fi
        fi
        echo "}"
      } > /etc/wifi-link/wpa_supplicant.conf )
    case "${WL_SEC}" in
      EAP-TLS) log "wifi_link: ${WL_IFACE} -> '${WL_SSID}' EAP-TLS as '${WL_IDENTITY}' (CA ${WL_CA_PATH}, cert ${WL_CERT_PATH}, key ${WL_KEY_PATH}, server name ${WL_DOMAIN:-not checked}), metric ${WL_METRIC}, table ${WL_TABLE}" ;;
      PEAP) log "wifi_link: ${WL_IFACE} -> '${WL_SSID}' PEAP/MSCHAPv2 as '${WL_IDENTITY}'${WL_ANON:+ (outer '${WL_ANON}')} (CA ${WL_CA_PATH}, server name ${WL_DOMAIN}), metric ${WL_METRIC}, table ${WL_TABLE}" ;;
      PSK) log "wifi_link: ${WL_IFACE} -> '${WL_SSID}' WPA-PSK, metric ${WL_METRIC}, table ${WL_TABLE}" ;;
    esac
    log "wifi_link: security ${WL_SEC}; ${WL_IGNORED} ignored"
  fi
else
  log "wifi_link=false"
fi
unset WL_KEYPW WL_PASSWORD
exit 0
