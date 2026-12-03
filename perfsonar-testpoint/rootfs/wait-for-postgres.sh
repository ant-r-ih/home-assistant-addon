#!/usr/bin/env bash
# Delay dependent daemons until PostgreSQL has completed recovery.
set -euo pipefail
for attempt in $(seq 1 180); do
  if pg_isready -q -h /var/run/postgresql; then
    exec "$@"
  fi
  sleep 1
done
echo "PostgreSQL did not become ready within 180 seconds" >&2
exit 1
