#!/usr/bin/env bash
# Speedtest push (supervisord program "speedtest-push"). Runs SINDAN's
# metrics_push_agent.py in document mode: the raw speedtest documents that
# the SINDAN Client add-on writes to /share/sindan/speedtest-raw (one JSON
# file per test: result, labels, byte-count windows; failed attempts too) are
# sent once each, in file name (test time) order, to the archive's data
# stream sindan_speedtest_raw, with meta.id = push_meta_id. Independent of
# push_agent (host metrics): a testpoint the archive pulls still pushes its
# speedtests, which cannot be pulled. Same archive settings and credentials
# as the metrics push agent (/etc/default/metrics-push-agent, written by
# run.sh from the add-on options).
. /etc/default/metrics-push-agent

if [ "${PUSH_SPEEDTEST:-false}" != "true" ]; then
  echo "[speedtest-push] disabled (speedtest_push: false)"
  exit 0
fi
if [ -z "${PUSH_OS_URL:-}" ] || [ -z "${PUSH_META_ID:-}" ]; then
  echo "[speedtest-push] push_url and push_meta_id are required; not started"
  exit 0
fi

mkdir -p "${PUSH_DOC_DIR}"
export PUSH_META_ID PUSH_OS_URL PUSH_OS_INSECURE PUSH_DOC_DIR
export PUSH_SCRAPE_URL="" PUSH_INDEX=sindan_speedtest_raw PUSH_INTERVAL=60
export PUSH_SPOOL_DIR=/data/speedtest-push
export PUSH_OS_AUTH_FILE=/etc/metrics-push-agent/auth
echo "[speedtest-push] ${PUSH_DOC_DIR} -> ${PUSH_OS_URL} ${PUSH_INDEX} as '${PUSH_META_ID}'"
exec python3 /opt/sindan/metrics_push_agent.py
