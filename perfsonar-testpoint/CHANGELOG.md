# Changelog

## 0.1.25

- `speedtest_push` (default on): the supervisord program `speedtest-push`
  ships the SINDAN Client add-on's raw speedtests (0.7.0,
  `/share/sindan/speedtest-raw`) to the archive's `sindan_speedtest_raw`
  with the push settings (`push_url`, `push_meta_id`, push account), also
  when `push_agent` is off. The speedtest is no longer a textfile metric.
- metrics_push_agent.py from sindan-client e8ad8df (document mode); the
  Wi-Fi exporter stays at e0d9fbc.

## 0.1.24

- Wi-Fi link settings in collapsible sections: Security (radio buttons
  EAP-TLS / PEAP / PSK) and SSID, then one section per method
  (`wifi_link_eap_tls`, `wifi_link_peap`, `wifi_link_psk`) and Advanced
  (`wifi_link_advanced`: interface, route metric, routing table). Only the
  section of the selected method is read; the log names the ignored ones.
  The flat options of earlier versions are still read while the section
  fields are empty.

## 0.1.23

- Wi-Fi link: `wifi_link_security` (dropdown EAP-TLS, PEAP, PSK) replaces
  `wifi_link_eap`; PSK (WPA2-Personal) with the passphrase in
  `wifi_link_password` (8-63 characters or 64 hex digits). A stored
  `wifi_link_eap` is still read while `wifi_link_security` is unset.

## 0.1.22

- The CA certificate field and DOCS say that a binary (DER) `.cer` must be
  converted to PEM first (`openssl x509 -inform der -in file.cer`). PEAP
  tested with eduroam (RIKEN, eduproxy.riken.jp).

## 0.1.21

- Wi-Fi link: PEAP (MSCHAPv2, e.g. eduroam) besides EAP-TLS:
  `wifi_link_eap` (TLS default, or PEAP), `wifi_link_password`,
  `wifi_link_anonymous_identity`. PEAP requires the CA certificate and
  `wifi_link_domain_suffix_match`, so the password only goes to the right
  RADIUS server.

## 0.1.20

- The Wi-Fi link scripts are shared with the SINDAN Client add-on (0.5.x):
  the option handling moved from run.sh to wifi-link-config.sh, and the
  DHCP client also writes the link's name servers and lease to
  /run/wifi-link (for SINDAN; unused here).
- Only the add-on that released the interface from NetworkManager hands it
  back (marker in /data): with the link off, this add-on no longer takes the
  interface from a SINDAN Client add-on that uses it.

## 0.1.19

- Wi-Fi link: the CA certificate, client certificate and key are pasted PEM
  only; paths under /ssl are no longer read and `map: ssl` is removed (the
  add-on does not see /ssl). A value that is not PEM disables the link with
  a log line. Paste the PEM into the options before updating.

## 0.1.18

- Names and descriptions of the options in the configuration page
  (translations/en.yaml; English only). The certificate and key fields say to
  paste the PEM as it is, and that the one-line field drops the line breaks,
  which the add-on restores (there is no multi-line text box).

## 0.1.16

- Wi-Fi link: `wifi_link_ca_cert`, `wifi_link_client_cert` and
  `wifi_link_private_key` take the pasted PEM (line breaks lost in the
  one-line form are restored by `pem-normalize.py`), or as before a path
  under `/ssl`. The key field is masked (`password?`). Pasted PEM is written
  to `/etc/wifi-link/` (root only, in the container).

## 0.1.15

- One branch: the measurement Wi-Fi link (0.1.12-0.1.14, branch `wifi-link`)
  is in `main`; it stays off unless `wifi_link` is switched on.
- The configuration page shows only `psconfig_host`, `syslog_target` and the
  switches `wifi_exporter`, `push_agent`, `wifi_link`; the settings of each
  part are optional ("Show unused optional configuration options"), with the
  same defaults as before (in run.sh).
- `timeout: 60`, so a stop leaves the Wi-Fi link time to hand the interface
  back to NetworkManager (HA default: 10 s).
- DOCS: ports 443 and 9100 must be free; Wi-Fi link troubleshooting.

## 0.1.14

- The Wi-Fi exporter holds the Wi-Fi lock in `/share/sindan/lock`, shared with
  the SINDAN Client add-on (0.3.3): its scans no longer overlap a speedtest on
  the same radio (a scan stalls traffic for seconds). SINDAN client e0d9fbc.

## 0.1.13

- Do not declare `/var/run` as a volume: being a symlink to `/run`, it was
  mounted over `/run` and hid the host D-Bus socket, so the Wi-Fi link could
  not release its interface from NetworkManager.

## 0.1.12

- Measurement Wi-Fi link (`wifi_link*` options, default off): associates a
  Wi-Fi interface with an EAP-TLS network (the Home Assistant OS supplicant
  has no EAP) without taking the default route from the wired link: high
  route metric, a source policy rule, an ARP filter for a shared subnet. The
  interface is released from the host NetworkManager while the link runs
  (`host_dbus`); certificates come from `/ssl` (`map: ssl`).
- SINDAN client 27417ac: the Wi-Fi exporter scans for real while the
  interface is associated (it reported only the current AP before).

## 0.1.11

- Add a metrics push agent (`push_*` options, default off) for testpoints the
  archive cannot poll: it scrapes the local node_exporter (host metrics plus the
  SINDAN textfile metrics) and writes them into the archive's OpenSearch
  (`prometheus_node`) in the shape of the archive's own pull, spooling under
  `/data` while the archive is unreachable. A stopgap until perfSONAR can push
  host metrics itself; it moved here from the SINDAN Client add-on.

## 0.1.10

- Serve the SINDAN textfile metrics from `/share/sindan/metrics` (`map: share`),
  shared with the SINDAN Client add-on: its iNonius speedtest results
  (`sindan_speedtest_*`) come out of `/node_exporter/metrics` with the Wi-Fi
  metrics, so the archive pulls them without any change on its side.
- SINDAN client 557614d (per-AP `sindan_wifi_neighbor_last_seen_timestamp_seconds`).
- 0.1.9 was a test build only (speedtest and push agent in this add-on); they
  live in the SINDAN Client add-on instead.

## 0.1.8

- Keep Apache on HTTPS so Home Assistant can retain host port 80.
- Wait for PostgreSQL recovery before starting pScheduler daemons.
- CI builds the ARM64 image and smoke-checks the packaged tools on pull requests
  and pushes to main; it no longer publishes to GHCR (packages cannot be public).

## 0.1.7

- Add version and architecture labels for prebuilt ARM64 images.
- Document build-once distribution without a public registry.

## 0.1.6
- Fix 0.1.5: the SINDAN Wi-Fi exporter failed with a shell syntax error and wrote no metrics.

## 0.1.5
- Fix the SINDAN Wi-Fi exporter dropping all its metrics when a hidden SSID is in range: iw prints its bytes as `\xNN`, and the backslash was not escaped in the label, so node_exporter rejected the whole textfile (`node_textfile_scrape_error 1`).

## 0.1.4
- Run perfSONAR's own `node_exporter` (host metrics at `https://<host>/node_exporter/metrics`); upstream installs it but never starts it. The systemd collector options are dropped (no systemd/dbus in the container).
- Add the SINDAN Wi-Fi exporter (non-aggressive neighbour scan only), served through node_exporter's textfile collector. Options `wifi_exporter` (default off), `wifi_interface`, `wifi_interval`.

## 0.1.3
- Fix local syslog: use modern `module(load="imuxsock" SysSock.Name=...)` syntax (the `$SystemLogSocketName` directive is rejected by rsyslog 8.x). Verified working in-container.

## 0.1.2
- Fix crash loop: don't `rm /dev/log` (read-only on HA). Point rsyslog's input socket at the journal path instead, best-effort.

## 0.1.1
- Fix `/dev/log` so local/pscheduler logs reach rsyslog and the syslog forwarder.
- Docs: use RFC 5737 example IPs.

## 0.1.0
- Initial release: perfSONAR testpoint add-on with `psconfig_host` and optional `syslog_target` options.
