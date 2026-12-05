# perfSONAR Testpoint

FROM ubuntu:22.04

ARG BUILD_VERSION
ARG BUILD_ARCH=aarch64
LABEL io.hass.name="perfSONAR Testpoint" \
      io.hass.description="perfSONAR Testpoint for Home Assistant" \
      io.hass.type="addon" \
      io.hass.version="${BUILD_VERSION}" \
      io.hass.arch="${BUILD_ARCH}" \
      org.opencontainers.image.source="https://github.com/ant-r-ih/home-assistant-addon" \
      org.opencontainers.image.version="${BUILD_VERSION}"

ENV container=docker
ENV LC_ALL=C
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y vim curl gnupg rsyslog net-tools less sysstat iproute2 dnsutils tcpdump software-properties-common supervisor jq \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# -----------------------------------------------------------------------

#
# PostgreSQL Server
#

ENV PG_VERSION=14 \
    PG_USER=postgres

ENV PG_HOME=/etc/postgresql/$PG_VERSION/main \ 
    PG_BINDIR=/usr/lib/postgresql/$PG_VERSION/bin \
    PGDATA=/var/lib/postgresql/$PG_VERSION/main

RUN apt-get update \
    && apt-get install -y postgresql-$PG_VERSION postgresql-client-$PG_VERSION \
    && rm -rf $PGDATA

RUN su - $PG_USER -c "$PG_BINDIR/pg_ctl init -D $PGDATA"
     
COPY --chown=$PG_USER:$PG_USER postgresql/postgresql.conf $PG_HOME/postgresql.conf
COPY --chown=$PG_USER:$PG_USER postgresql/pg_hba.conf $PG_HOME/pg_hba.conf

RUN su - $PG_USER -c "$PG_BINDIR/pg_ctl start -w -t 60 -D $PGDATA"

# -----------------------------------------------------------------------

# Rsyslog

COPY rsyslog/rsyslog /etc/init.d/rsyslog
COPY rsyslog/rsyslog.conf /etc/rsyslog.conf
COPY rsyslog/listen.conf /etc/rsyslog.d/listen.conf
COPY rsyslog/python-pscheduler.conf /etc/rsyslog.d/python-pscheduler.conf
COPY rsyslog/owamp-syslog.conf /etc/rsyslog.d/owamp-syslog.conf

# -----------------------------------------------------------------------------

RUN curl -o /etc/apt/sources.list.d/perfsonar-release.list https://downloads.perfsonar.net/debian/perfsonar-release.list \
    && curl https://downloads.perfsonar.net/debian/perfsonar-release.gpg.key | apt-key add - \
    && add-apt-repository universe

RUN apt-get update \
    && apt-get install -y perfsonar-testpoint \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# -----------------------------------------------------------------------------
# Home Assistant add-on additions (not in upstream perfsonar-testpoint-docker):
#  - run perfSONAR's own node_exporter (host metrics; upstream never starts it)
#  - SINDAN Wi-Fi exporter (non-aggressive neighbour scan only), feeding
#    node_exporter's textfile collector. Pinned to a sindan-client commit.
#  - measurement Wi-Fi link (wifi_link): EAP-TLS supplicant and DHCP client,
#    since the Home Assistant OS supplicant has no EAP.

ARG SINDAN_REF=e0d9fbc907fd39e6af023c4808c81b25f5e20aca
# metrics_push_agent.py with document mode (raw speedtests), pinned apart
# from the Wi-Fi exporter.
ARG SINDAN_AGENT_REF=e8ad8dfa438ef436030dd9d66c46f033f1f34995

RUN apt-get update \
    && apt-get install -y iw wpasupplicant udhcpc nftables dbus \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

RUN mkdir -p /opt/sindan /var/lib/prometheus/node-exporter \
    && curl -fsSL https://github.com/ikob/sindan-client/archive/${SINDAN_REF}.tar.gz \
       | tar -xz -C /opt/sindan --strip-components=2 \
           sindan-client-${SINDAN_REF}/linux/sindan_exporter.sh \
           sindan-client-${SINDAN_REF}/linux/sindan_func1.sh \
    && curl -fsSL https://github.com/ikob/sindan-client/archive/${SINDAN_AGENT_REF}.tar.gz \
       | tar -xz -C /opt/sindan --strip-components=2 \
           sindan-client-${SINDAN_AGENT_REF}/linux/metrics_push_agent.py

COPY rootfs/node-exporter.sh /usr/local/bin/node-exporter.sh
COPY rootfs/sindan-exporter-loop.sh /usr/local/bin/sindan-exporter-loop.sh
COPY rootfs/metrics-push-agent.sh /usr/local/bin/metrics-push-agent.sh
COPY rootfs/speedtest-push.sh /usr/local/bin/speedtest-push.sh
COPY rootfs/wifi-link.sh /usr/local/bin/wifi-link.sh
COPY rootfs/wifi-link-udhcpc.sh /usr/local/bin/wifi-link-udhcpc.sh
COPY rootfs/pem-normalize.py /usr/local/bin/pem-normalize.py
COPY rootfs/wifi-link-config.sh /usr/local/bin/wifi-link-config.sh
RUN chmod +x /usr/local/bin/node-exporter.sh /usr/local/bin/sindan-exporter-loop.sh \
             /usr/local/bin/metrics-push-agent.sh /usr/local/bin/speedtest-push.sh \
             /usr/local/bin/wifi-link.sh \
             /usr/local/bin/wifi-link-udhcpc.sh /usr/local/bin/pem-normalize.py \
             /usr/local/bin/wifi-link-config.sh

# -----------------------------------------------------------------------------

RUN mkdir -p /var/log/supervisor 
ADD supervisord.conf /etc/supervisord.conf

# The following ports are used:
# pScheduler: 443
# owamp:861, 8760-9960 (tcp and udp)
# twamp: 862, 18760-19960 (tcp and udp)
# simplestream: 5890-5900
# nuttcp: 5000, 5101
# iperf2: 5001
# iperf3: 5201
# ntp: 123 (udp)
EXPOSE 123/udp 443 861 862 5000 5001 5101 5201 5890-5900 8760-9960/tcp 8760-9960/udp 18760-19960/tcp 18760-19960/udp

# add logging and postgres directory. Not /var/run (upstream has it): /var/run
# is a symlink to /run, so that volume would be mounted over /run and hide the
# host D-Bus socket (/run/dbus, host_dbus) the Wi-Fi link needs.
VOLUME ["/var/lib/pgsql", "/var/log", "/etc/rsyslog.d" ]

# -----------------------------------------------------------------------------
# Home Assistant add-on wrapper: injects HA options (psconfig_host,
# syslog_target, wifi_*) into the config files above, then execs the same
# supervisord command as upstream.
COPY rootfs/wait-for-postgres.sh /usr/local/bin/wait-for-postgres.sh
RUN chmod +x /usr/local/bin/wait-for-postgres.sh
COPY rootfs/run.sh /run.sh
RUN chmod +x /run.sh

CMD ["/run.sh"]
