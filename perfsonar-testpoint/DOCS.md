# perfSONAR Testpoint — Documentation

This add-on packages the upstream
[perfsonar/perfsonar-testpoint-docker](https://github.com/perfsonar/perfsonar-testpoint-docker)
(supervisord variant) and adds a wrapper script that injects the Home
Assistant options into the configuration before starting the perfSONAR
services. It also starts perfSONAR's host-metrics `node_exporter` and,
optionally, the SINDAN Wi-Fi exporter (see below).

## How it works

The Dockerfile is the upstream one (builds from `ubuntu:22.04`, installs
`perfsonar-testpoint` from the perfSONAR apt repo, runs everything under
`supervisord`). The main addition is `rootfs/run.sh`, set as the container
`CMD`. On start it:

1. Reads `/data/options.json` (the add-on options).
2. If `psconfig_host` is set, writes
   `/etc/perfsonar/psconfig/pscheduler-agent.json` with a single remote:
   ```json
   {"remotes": [{"url": "https://<psconfig_host>/psconfig/psconfig.json", "configure-archives": true}]}
   ```
3. If `syslog_target` is set, appends a UDP forwarding rule to
   `/etc/rsyslog.conf`. The rule is wrapped in markers and regenerated on each
   start, so restarts never stack duplicates.
4. Writes the `wifi_*` options to `/etc/default/sindan-exporter`.
5. Execs `/usr/bin/supervisord -c /etc/supervisord.conf`.

Because perfSONAR measurement traffic must reach the host directly, the add-on
runs with `host_network: true` and the `NET_ADMIN` / `NET_RAW` capabilities.

## Host metrics and the SINDAN Wi-Fi exporter

perfSONAR publishes host metrics through Apache, and the archive's psconfig
`hostmetrics` agent pulls them from each address:

- `https://<host>/node_exporter/metrics` — `node_exporter` on
  `localhost:9100`, with perfSONAR's options from `/etc/default/node_exporter`
- `https://<host>/perfsonar_host_exporter/` — pScheduler / psconfig metrics

Upstream installs `node_exporter` but never starts it (it relies on systemd).
This add-on runs it under supervisord (`rootfs/node-exporter.sh`) with the same
options, except that the systemd collector options are dropped (there is no
systemd in the container), and with node_exporter's textfile collector
reading `/share/sindan/metrics`. That directory is shared (`map: share`)
with the SINDAN Client add-on, whose iNonius speedtest results
(`sindan_speedtest_*`) are thus served here too, pulled by the archive with the
host metrics.

With `wifi_exporter: true`, the supervisord program `sindan-exporter` runs
SINDAN's `sindan_exporter.sh` (from
[sindan-client](https://github.com/ikob/sindan-client), pinned by the
`SINDAN_REF` build argument) every `wifi_interval` seconds. It writes
`sindan_wifi.prom` into the textfile directory, so the `sindan_wifi_*` metrics
come out of the same `/node_exporter/metrics` endpoint as the host metrics; the
archive needs no extra target. Only SINDAN's non-aggressive measurement is
included: it reads the kernel's BSS cache (`iw dev <if> scan dump`) and
triggers a real scan only if the cache is empty, so the interval also caps
how often a real scan is triggered.

| Metric | Description |
| --- | --- |
| `sindan_wifi_neighbor_rssi_dbm{ifname,bssid,ssid,mode,band,channel,bandwidth,security}` | RSSI of each neighbour AP |
| `sindan_wifi_neighbors{ifname}` | number of neighbour APs |
| `sindan_wifi_scan_success{ifname}` | 1 if the latest collection returned APs |
| `sindan_wifi_scan_triggered{ifname}` | 1 if a real scan had to be triggered |
| `sindan_wifi_scan_timestamp_seconds{ifname}` | time of the last successful collection |

Note that the neighbour SSIDs/BSSIDs become visible to whoever can read
`/node_exporter/metrics`.

## Pushing metrics to the archive

The archive normally *pulls* these metrics (psconfig `hostmetrics`). A
testpoint the archive cannot reach (behind NAT, a firewall) can *push* them
instead: with `push_agent: true` the supervisord program `metrics-push-agent`
runs SINDAN's `metrics_push_agent.py`, which scrapes the local node_exporter
every `push_interval` seconds and writes the samples into the archive's
OpenSearch (`prometheus_node`) in the same document shape the archive's own
pull produces, so the same dashboards apply. It only makes outbound HTTPS
requests to `push_url`. `@timestamp` is the scrape time on the testpoint, and
batches that cannot be delivered are spooled under `/data` and re-sent in
order, so an outage leaves no gap.

Use either pull or push for a testpoint, not both: the two would store the
same metrics twice under different `meta.id`s. The archive account should be
write-only: index into `prometheus_*` only (cluster permission
`indices:data/write/bulk`, index action group `index`).

The push mode is a stopgap until perfSONAR itself can push host metrics
(it only pulls them today, while pScheduler pushes measurement results).

## Measurement Wi-Fi link (EAP-TLS, PEAP, PSK)

The SINDAN Client add-on has the same link (same scripts), for SINDAN to
diagnose it. Switch the link on in only one of the two for an interface;
only the add-on that took the interface from NetworkManager hands it back.

With `wifi_link: true` the supervisord program `wifi-link` associates
the interface (Advanced, default `wlan0`) with a WPA network (EAP-TLS, PEAP or PSK), for measurements
over Wi-Fi (for example SINDAN's speedtest bound to that interface). The wired
link stays the host's default route. Home Assistant OS cannot do this itself:
its wpa_supplicant is built without EAP, so the supplicant and a DHCP client
run in this add-on, and the interface is released from the host's
NetworkManager (`host_dbus`) while the program runs and handed back when it
stops.

On a DHCP lease the program sets:

- the address and a default route with metric (Advanced, default
  600), so the wired link (metric 100) stays preferred;
- a policy rule `from <wifi address> lookup <routing table (Advanced)>` with the
  Wi-Fi default route in that table, so traffic bound to the Wi-Fi address
  (`iperf3 -B`, `owping -S`, ...) leaves over Wi-Fi; traffic bound to the
  interface (`inonius_v3cli -i`, `ping -I`) does anyway;
- an ARP filter (nftables table `arp wifi_link`): the Wi-Fi interface answers
  ARP only for its own address and the others not for it. This matters when
  both links land in the same subnet (dynamic VLAN); sysctls such as
  `arp_ignore` are read-only in an add-on.

DNS is not changed. Paste the CA certificate, the client certificate and the
private key into their options as PEM, i.e. the PEM file as it is, from the
`-----BEGIN` line to the `-----END` line. The fields are one line: Home
Assistant has no multi-line text box for add-on options, so the line breaks
disappear when pasted. That is expected; the add-on restores them. No files
are needed. The options are included in Home Assistant backups, so protect
those backups (the key itself stays encrypted when
`wifi_link_private_key_password` is set).

While the interface is associated, the Wi-Fi exporter scans for real on each
collection (a short off-channel scan every `wifi_interval` seconds). A scan
stalls traffic on the link for its duration (about 3 s, RTT up twenty-fold),
so the exporter holds the Wi-Fi lock in `/share/sindan/lock`, which the SINDAN
Client add-on (0.3.3 or later) also holds for its scans and Wi-Fi speedtests:
they never overlap.

## Options

The configuration page shows `psconfig_host`, `syslog_target` and the three
switches `wifi_exporter`, `push_agent` and `wifi_link`. The settings of each
part are optional and hidden until you turn on **Show unused optional
configuration options**; options that have a value are always shown. Defaults
are given below.

### `psconfig_host`

Host part (FQDN or IP) of the psconfig remote. The add-on builds the URL as
`https://<psconfig_host>/psconfig/psconfig.json`. Example: `192.0.2.1`.

If left blank, the upstream `pscheduler-agent.json` is left untouched (empty
`remotes`), so the agent runs but pulls no remote configuration.

### `syslog_target`

Optional rsyslog forwarding target. Accepts:

- `host` → forwards to `host` on UDP **514** (default)
- `host:port` → forwards to the given port on UDP

Example: `loghost.example.org` or `192.0.2.10:5514`. Forwarding uses UDP
(`*.* @host:port`). Leave blank to disable.

### `wifi_exporter`

Run the SINDAN Wi-Fi exporter (default `false`).

### `wifi_interface`

Wi-Fi interface to scan (default `wlan0`). It does not need to be associated.

### `wifi_interval`

Seconds between collections (default `600`, minimum `60`).

### `push_agent`

`true` pushes this testpoint's metrics to the archive (default `false`).

### `push_url`

The archive's OpenSearch URL, e.g. `https://192.0.2.1/opensearch`.

### `push_meta_id`

Stable id of this testpoint, stored as `meta.id` (the archive's pull uses the
address it polls). Required for the push agent to start.

### `push_user` / `push_password`

The archive account. Stored in a root-only file in the container, never
logged.

### `push_insecure`

`true` (default) skips TLS verification, for an archive with a self-signed
certificate.

### `push_interval`

Seconds between pushes (default `60`, minimum `10`).

### `speedtest_push`

`true` (default) ships the SINDAN Client add-on's raw speedtests
(`/share/sindan/speedtest-raw`, one JSON file per test, failed attempts too)
to the archive's `sindan_speedtest_raw`, each file once, in test order (the
supervisord program `speedtest-push`, SINDAN's `metrics_push_agent.py` in
document mode). It uses `push_url`, `push_meta_id`, `push_user` /
`push_password` and `push_insecure`, also when `push_agent` is off: the
archive can pull host metrics, but not the speedtests. The archive's SINDAN
speedtest dashboards and alerts read them.

### Wi-Fi link settings

The main settings are `wifi_link` (on/off), **Security**
(`wifi_link_security`, radio buttons: `EAP-TLS` default, `PEAP`, `PSK`) and
**SSID** (`wifi_link_ssid`). Below them is one collapsible section per
method; only the section of the selected method is read, the others are
ignored (the form cannot disable them; the log says which were ignored).

- **EAP-TLS settings** (`wifi_link_eap_tls`): identity, CA certificate,
  client certificate, private key (all required), private key password,
  RADIUS server name (`domain_suffix_match`).
- **PEAP settings** (`wifi_link_peap`, MSCHAPv2, e.g. eduroam): user name,
  password, CA certificate and RADIUS server name (all required: the TLS
  tunnel to the RADIUS server is all that protects the password), optional
  outer identity.
- **PSK settings** (`wifi_link_psk`, WPA2-Personal): passphrase (8-63
  characters, or 64 hex digits).
- **Advanced** (`wifi_link_advanced`): interface (default `wlan0`; not the
  interface Home Assistant itself uses), route metric (default 600, above the
  wired route) and routing table / rule priority of the source rule (default
  600).

Certificates and keys are pasted as PEM: the file as it is, from the
`-----BEGIN` line to the `-----END` line. The fields are one line (no
multi-line text box), so the line breaks disappear when pasted; the add-on
restores them. A binary (DER) `.cer` must be converted first
(`openssl x509 -inform der -in file.cer`); an encrypted key must be PKCS#8
(`-----BEGIN ENCRYPTED PRIVATE KEY-----`; `openssl pkcs8 -topk8`). Key fields
are masked. The settings are included in Home Assistant backups; protect
them.

Settings from versions before 0.1.24 (Testpoint) / 0.6.0 (SINDAN Client)
with flat names (`wifi_link_identity`, `wifi_link_ca_cert`, ...) are still
read when the section field is empty.

## Ports

With `host_network: true` the container uses the host's ports directly. The
key perfSONAR ports (see upstream for the full range) are:

| Port | Protocol | Purpose |
| --- | --- | --- |
| 443 | TCP | pScheduler API, `/node_exporter/metrics`, `/perfsonar_host_exporter` (HTTPS, Apache) |
| 9100 | TCP | node_exporter (localhost; proxied on 443) |
| 861 | TCP | OWAMP control |
| 862 | TCP | TWAMP control |
| 5201 | TCP | iperf3 throughput |
| 8760–9960 | TCP/UDP | OWAMP test ports |
| 18760–19960 | TCP/UDP | TWAMP test ports |

Ensure the host firewall allows these from the nodes that will test against
this host. Ports 443 and 9100 must be free on the host: another add-on that
already listens there (an NGINX/SSL proxy on 443, for example) stops Apache
or node_exporter from starting, and with them the pScheduler API and the host
metrics.

## Architecture note (aarch64)

The image installs perfSONAR from the apt repository at build time rather than
pulling a prebuilt `perfsonar/testpoint` image, so it can build natively for
arm64. If the CI build fails fetching packages, confirm the perfSONAR apt
repository serves arm64 for the Ubuntu release used in the Dockerfile.

## Testing

From another perfSONAR host:

```bash
owping <this-host>
pscheduler task throughput --dest <this-host>
```

## Troubleshooting

- **psconfig not applying** — Check the add-on log for the
  `psconfig remote set -> ...` line and verify the URL is reachable
  (`https://<psconfig_host>/psconfig/psconfig.json`).
- **No logs at the remote collector** — Confirm `syslog_target` is set, the
  collector listens on UDP, and the host firewall permits the traffic.
- **Build fails on ARM** — See the Architecture note above.
- **`node_exporter` keeps restarting with `address already in use`** —
  something else on the host already listens on port 9100, for example the
  Wi-Fi exporter of SINDAN-client add-on 0.1.x. Update SINDAN-client to 0.2.0
  or later (it no longer has an exporter); the Wi-Fi metrics come from here.
- **apache2 or node_exporter `FATAL` in the log** — another process holds
  port 443 or 9100 on the host (see Ports).
- **wlan0 stays unmanaged after the add-on stopped** — the Wi-Fi link hands
  the interface back to NetworkManager on stop (within `timeout: 60`); after a
  hard kill run `nmcli device set wlan0 managed yes` on the host, or reboot.
  Do not enable `wifi_link` on the interface that is the host's own uplink.
- **`sindan_wifi_scan_success` is 0** — check `wifi_interface` and that the
  interface is up (`iw dev`).
- **Push agent logs `send failed (...)`** — the batches are spooled and re-sent;
  check `push_url`, the account and that HTTPS to the archive is allowed.
  `HTTP Error 403` means the account lacks write access to `prometheus_*`.

## Credits

Based on perfsonar/perfsonar-testpoint-docker (Apache-2.0). See the bundled
`LICENSE`.

Maintainer: Katsushi Kobayashi &lt;ikob@riken.org&gt;

## Prebuilt image distribution (optional)

Installing from this repository builds the image on the device, which takes a
long time and writes a lot to an SD card. To avoid that, build the image once
on an ARM64 machine (`docker build --platform linux/arm64 perfsonar-testpoint`)
and let Supervisor pull it instead: use a copy of this add-on definition, in
the device's local add-on directory, whose `config.yaml` adds `image:` pointing
at a registry the device can reach, with `version` equal to the pushed tag.
Runtime options are unchanged. A registry bound to the build machine's
loopback and reached over an SSH reverse tunnel is enough; the tunnel is
needed only while Supervisor installs or updates the add-on.

Increment the version when changing a release. The CI build's packaged-tool
smoke check is not a full perfSONAR service test; validate measurement
endpoints on a test device before fleet deployment.
