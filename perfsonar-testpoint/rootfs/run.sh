#!/usr/bin/env bash
# Home Assistant add-on wrapper for the perfSONAR testpoint container.
#
# It reads the HA add-on options from /data/options.json, injects them into
# the config files, then hands off to supervisord.
#
#   psconfig_host   -> compose/psconfig/pscheduler-agent.json  "remotes" entry
#                      URL template: https://<host>/psconfig/psconfig.json
#   syslog_target   -> /etc/rsyslog.conf forwarding rule (host[:port], UDP,
#                      default port 514). Empty => no forwarding.
#   wifi_*          -> /etc/default/sindan-exporter (SINDAN Wi-Fi exporter)
#   push_*          -> /etc/default/metrics-push-agent + /etc/metrics-push-agent/auth
#   wifi_link*      -> /etc/default/wifi-link + /etc/wifi-link/wpa_supplicant.conf
set -euo pipefail

OPTIONS_FILE="/data/options.json"
PSCONFIG_AGENT="/etc/perfsonar/psconfig/pscheduler-agent.json"
RSYSLOG_CONF="/etc/rsyslog.conf"

log() { echo "[perfsonar-testpoint] $*"; }

get_opt() {
  # $1 = jq path, $2 = default
  if [ -f "${OPTIONS_FILE}" ]; then
    local val
    val="$(jq -r "${1} // empty" "${OPTIONS_FILE}" 2>/dev/null || true)"
    [ -n "${val}" ] && echo "${val}" || echo "${2}"
  else
    echo "${2}"
  fi
}

PSCONFIG_HOST="$(get_opt '.psconfig_host' '')"
SYSLOG_TARGET="$(get_opt '.syslog_target' '')"

log "starting; psconfig_host='${PSCONFIG_HOST:-<unset>}' syslog_target='${SYSLOG_TARGET:-<unset>}'"

# --- psconfig remote -------------------------------------------------------
# Generate the pscheduler-agent.json remote from the host. If no host is
# provided, leave the upstream file as-is (empty remotes => agent idles).
if [ -n "${PSCONFIG_HOST}" ]; then
  PSCONFIG_URL="https://${PSCONFIG_HOST}/psconfig/psconfig.json"
  mkdir -p "$(dirname "${PSCONFIG_AGENT}")"
  jq -n --arg url "${PSCONFIG_URL}" \
    '{remotes: [{url: $url, "configure-archives": true}]}' \
    > "${PSCONFIG_AGENT}"
  log "psconfig remote set -> ${PSCONFIG_URL}"
else
  log "no psconfig_host set; leaving ${PSCONFIG_AGENT} unchanged"
fi

# --- syslog forwarding -----------------------------------------------------
# Append a single UDP forwarding rule when a target is configured. Accept
# host or host:port; default port 514. Idempotent (strip our previous block
# first) so restarts don't stack duplicate rules.
HA_MARK_BEGIN="# >>> HA add-on syslog forwarding >>>"
HA_MARK_END="# <<< HA add-on syslog forwarding <<<"

if [ -f "${RSYSLOG_CONF}" ]; then
  # Remove any previously injected block.
  sed -i "/${HA_MARK_BEGIN}/,/${HA_MARK_END}/d" "${RSYSLOG_CONF}" || true

  if [ -n "${SYSLOG_TARGET}" ]; then
    case "${SYSLOG_TARGET}" in
      *:*) SL_HOST="${SYSLOG_TARGET%:*}"; SL_PORT="${SYSLOG_TARGET##*:}" ;;
      *)   SL_HOST="${SYSLOG_TARGET}";    SL_PORT="514" ;;
    esac
    {
      echo "${HA_MARK_BEGIN}"
      echo "*.* @${SL_HOST}:${SL_PORT}"
      echo "${HA_MARK_END}"
    } >> "${RSYSLOG_CONF}"
    log "syslog forwarding -> ${SL_HOST}:${SL_PORT} (UDP)"
  else
    log "no syslog_target set; forwarding disabled"
  fi
fi

# --- make local syslog work without touching read-only /dev ----------------
# The Ubuntu base image ships /dev/log as a dangling symlink to the systemd
# journal socket (/run/systemd/journal/dev-log), and on the HA runtime /dev is
# read-only, so we cannot remove or replace /dev/log. Instead we tell rsyslog's
# imuxsock module to listen on the symlink's target (under /run, which is
# writable); /dev/log then resolves to a real socket and local syslog (logger,
# pscheduler daemons, ...) reaches rsyslog -- and the syslog_target forwarder.
#
# Must use the modern module() syntax: the legacy "$SystemLogSocketName"
# directive is rejected by rsyslog 8.x ("invalid or yet-unknown config file
# command"). Verified working in-container (v0.1.3). Best-effort: never abort
# startup if this fails.
DEV_LOG_SOCK="/run/systemd/journal/dev-log"
mkdir -p "$(dirname "${DEV_LOG_SOCK}")" 2>/dev/null || true
if grep -q '^\$ModLoad imuxsock' /etc/rsyslog.conf; then
  sed -i "s#^\\\$ModLoad imuxsock.*#module(load=\"imuxsock\" SysSock.Name=\"${DEV_LOG_SOCK}\")#" \
    /etc/rsyslog.conf || true
  log "set rsyslog imuxsock socket -> ${DEV_LOG_SOCK}"
fi

# --- SINDAN Wi-Fi exporter ------------------------------------------------
# Settings for the supervisord program "sindan-exporter"; regenerated on each
# start. Its metrics are served by node_exporter (textfile collector).
WIFI_EXPORTER="$(get_opt '.wifi_exporter' 'false')"
WIFI_INTERFACE="$(get_opt '.wifi_interface' 'wlan0')"
WIFI_INTERVAL="$(get_opt '.wifi_interval' '600')"
{
  printf 'WIFI_EXPORTER=%q\n' "${WIFI_EXPORTER}"
  printf 'WLAN_IF=%q\n' "${WIFI_INTERFACE}"
  printf 'WIFI_INTERVAL=%q\n' "${WIFI_INTERVAL}"
} > /etc/default/sindan-exporter
log "wifi_exporter=${WIFI_EXPORTER} (interface ${WIFI_INTERFACE}, every ${WIFI_INTERVAL}s)"

# --- metrics push agent -----------------------------------------------------
# Settings for the supervisord program "metrics-push-agent". The credentials
# go to a root-only file, not to the environment or the log. The spool lives
# under /data so undelivered batches survive add-on restarts.
PUSH_AGENT="$(get_opt '.push_agent' 'false')"
PUSH_URL="$(get_opt '.push_url' '')"
PUSH_META_ID="$(get_opt '.push_meta_id' '')"
PUSH_USER="$(get_opt '.push_user' '')"
PUSH_PASSWORD="$(get_opt '.push_password' '')"
# Not get_opt: "// empty" would turn an explicit false into the default true.
PUSH_INSECURE="$(jq -r '.push_insecure | if . == null then true else . end' "${OPTIONS_FILE}" 2>/dev/null || echo true)"
PUSH_INTERVAL="$(get_opt '.push_interval' '60')"
# (get_opt reads false as unset)
PUSH_SPEEDTEST="$(jq -r '.speedtest_push | if . == null then true else . end' "${OPTIONS_FILE}" 2>/dev/null || echo true)"
{
  printf 'PUSH_AGENT=%q\n' "${PUSH_AGENT}"
  printf 'PUSH_SCRAPE_URL=%q\n' "http://localhost:9100/metrics"
  printf 'PUSH_OS_URL=%q\n' "${PUSH_URL}"
  printf 'PUSH_META_ID=%q\n' "${PUSH_META_ID}"
  printf 'PUSH_OS_INSECURE=%q\n' "$([ "${PUSH_INSECURE}" = "true" ] && echo yes || echo no)"
  printf 'PUSH_INTERVAL=%q\n' "${PUSH_INTERVAL}"
  printf 'PUSH_SPOOL_DIR=%q\n' "/data/metrics-push-spool"
  printf 'PUSH_SPEEDTEST=%q\n' "${PUSH_SPEEDTEST}"
  printf 'PUSH_DOC_DIR=%q\n' "/share/sindan/speedtest-raw"
} > /etc/default/metrics-push-agent
install -d -m 700 /etc/metrics-push-agent
# Empty when no user is set: the agent then sends no Authorization header.
( umask 077; { [ -n "${PUSH_USER}" ] && printf '%s:%s\n' "${PUSH_USER}" "${PUSH_PASSWORD}"; true; } \
    > /etc/metrics-push-agent/auth )
unset PUSH_PASSWORD
log "speedtest_push=${PUSH_SPEEDTEST} (/share/sindan/speedtest-raw -> sindan_speedtest_raw)"
log "push_agent=${PUSH_AGENT} (${PUSH_URL:-<no url>} as '${PUSH_META_ID:-<no id>}', user '${PUSH_USER:-<none>}', every ${PUSH_INTERVAL}s)"

# --- measurement Wi-Fi link (EAP-TLS) --------------------------------------
# Settings for the supervisord program "wifi-link" (shared with the SINDAN
# Client add-on): see wifi-link-config.sh.
OPTIONS_FILE="${OPTIONS_FILE}" /usr/local/bin/wifi-link-config.sh

# HA Core owns port 80 on the host; perfSONAR serves its API over HTTPS.
sed -i '/^[[:space:]]*Listen[[:space:]]\+80[[:space:]]*$/d' /etc/apache2/ports.conf

# --- hand off to upstream supervisord (unchanged) --------------------------
log "exec supervisord"
exec /usr/bin/supervisord -c /etc/supervisord.conf
