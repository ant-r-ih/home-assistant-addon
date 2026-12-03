#!/usr/bin/env bash
# Metrics push agent (supervisord program "metrics-push-agent"). Runs SINDAN's
# metrics_push_agent.py: scrapes this testpoint's node_exporter (host metrics
# plus the SINDAN textfile metrics) and writes the samples into the perfSONAR
# archive's OpenSearch as prometheus_node documents, in the shape the
# archive's own pull (hostmetrics) produces. For testpoints the archive cannot
# poll; outbound HTTPS only. Settings come from /etc/default/metrics-push-agent
# and the credentials from /etc/metrics-push-agent/auth, both written by
# run.sh from the add-on options.
. /etc/default/metrics-push-agent

if [ "${PUSH_AGENT:-false}" != "true" ]; then
  echo "[metrics-push-agent] disabled (push_agent: false)"
  exit 0
fi
if [ -z "${PUSH_OS_URL:-}" ] || [ -z "${PUSH_META_ID:-}" ]; then
  echo "[metrics-push-agent] push_url and push_meta_id are required; not started"
  exit 0
fi

export PUSH_SCRAPE_URL PUSH_META_ID PUSH_OS_URL PUSH_OS_INSECURE PUSH_INTERVAL PUSH_SPOOL_DIR
export PUSH_OS_AUTH_FILE=/etc/metrics-push-agent/auth
echo "[metrics-push-agent] ${PUSH_SCRAPE_URL} -> ${PUSH_OS_URL} as '${PUSH_META_ID}' every ${PUSH_INTERVAL}s (spool ${PUSH_SPOOL_DIR})"
exec python3 /opt/sindan/metrics_push_agent.py
