//! Local mDNS discovery, LAN/Tailscale IP selection, QR pairing URIs, and ADB USB forwarding.

use std::net::IpAddr;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::thread;

use anyhow::{Context, Result, bail, ensure};
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use serde::{Deserialize, Serialize};

use crate::proto::{DEFAULT_PORT, DiscoveredPeer};

/// mDNS service type advertised by OpenCam v2 phones.
pub const MDNS_SERVICE: &str = "_opencam2._udp.local.";

/// Decoded QR / deep-link pairing payload (`opencam2://host:port?fp=<hex>&tok=<token>&name=<name>&alt=<ip2>`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingLink {
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub token: String,
    pub name: String,
    /// Optional secondary reachable IPs (e.g. Tailscale IP alongside LAN IP).
    #[serde(default)]
    pub alt_hosts: Vec<String>,
}

impl PairingLink {
    /// All candidate hosts in priority order (primary LAN first, then Tailscale/alt).
    #[must_use]
    pub fn all_hosts(&self) -> Vec<&str> {
        let mut out = Vec::with_capacity(1 + self.alt_hosts.len());
        out.push(self.host.as_str());
        for h in &self.alt_hosts {
            if !h.is_empty() && h != &self.host {
                out.push(h.as_str());
            }
        }
        out
    }

    /// Format into a compact `opencam2://` QR string.
    #[must_use]
    pub fn to_uri(&self) -> String {
        let safe_name: String = self
            .name
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
            .take(28)
            .collect();
        let alt = if self.alt_hosts.is_empty() {
            String::new()
        } else {
            format!("&alt={}", self.alt_hosts.join(","))
        };
        format!(
            "opencam2://{}:{}?fp={}&tok={}&name={}{}",
            self.host, self.port, self.fingerprint, self.token, safe_name, alt
        )
    }

    /// Parse an `opencam2://` pairing URI.
    pub fn parse(uri: &str) -> Result<Self> {
        let rest = uri
            .trim()
            .strip_prefix("opencam2://")
            .context("pairing link must start with opencam2://")?;
        let (authority, query) = rest.split_once('?').unwrap_or((rest, ""));
        let (host, port) = match authority.rsplit_once(':') {
            Some((h, p)) => (h.to_owned(), p.parse::<u16>().context("invalid port")?),
            None => (authority.to_owned(), DEFAULT_PORT),
        };
        ensure!(!host.is_empty(), "missing host in pairing link");

        let mut fingerprint = String::new();
        let mut token = String::new();
        let mut name = String::from("OpenCam");
        let mut alt_hosts = Vec::new();
        for pair in query.split('&').filter(|s| !s.is_empty()) {
            if let Some((k, v)) = pair.split_once('=') {
                match k {
                    "fp" => fingerprint = v.to_ascii_lowercase(),
                    "tok" => token = v.to_owned(),
                    "name" if !v.is_empty() => name = v.to_owned(),
                    "alt" if !v.is_empty() => {
                        alt_hosts = v
                            .split(',')
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_owned)
                            .collect();
                    }
                    _ => {}
                }
            }
        }
        Ok(Self {
            host,
            port,
            fingerprint,
            token,
            name,
            alt_hosts,
        })
    }
}

/// Return the best reachable IPv4 addresses on this machine, preferring Tailscale (100.64.0.0/10) and LAN.
#[must_use]
pub fn local_ipv4_addrs() -> Vec<(String, &'static str)> {
    let Ok(ifaces) = if_addrs::get_if_addrs() else {
        return Vec::new();
    };
    let mut addrs = Vec::new();
    for iface in ifaces {
        if iface.is_loopback() {
            continue;
        }
        if let IpAddr::V4(v4) = iface.ip() {
            let octets = v4.octets();
            let kind = if octets[0] == 100 && (64..=127).contains(&octets[1]) {
                "tailscale"
            } else if octets[0] == 192 && octets[1] == 168
                || octets[0] == 10
                || (octets[0] == 172 && (16..=31).contains(&octets[1]))
            {
                "wifi"
            } else {
                continue;
            };
            addrs.push((v4.to_string(), kind));
        }
    }
    addrs.sort_by_key(|(_, kind)| if *kind == "wifi" { 0 } else { 1 });
    addrs.dedup_by(|a, b| a.0 == b.0);
    addrs
}

/// Background mDNS browser keeping a live list of discovered OpenCam v2 phones.
pub struct Discovery {
    daemon: Option<ServiceDaemon>,
    peers: Arc<Mutex<Vec<(String, DiscoveredPeer)>>>,
}

impl std::fmt::Debug for Discovery {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Discovery")
            .field("active", &self.daemon.is_some())
            .finish()
    }
}

impl Discovery {
    /// Start browsing for `_opencam2._udp.local.` peers.
    pub fn start() -> Self {
        let peers = Arc::new(Mutex::new(Vec::new()));
        let Ok(daemon) = ServiceDaemon::new() else {
            return Self {
                daemon: None,
                peers,
            };
        };
        if let Ok(receiver) = daemon.browse(MDNS_SERVICE) {
            let peers_bg = Arc::clone(&peers);
            let _ = thread::Builder::new()
                .name("opencam-mdns".into())
                .spawn(move || {
                    while let Ok(event) = receiver.recv() {
                        match event {
                            ServiceEvent::ServiceResolved(info) => {
                                let Some(addr) = info
                                    .get_addresses_v4()
                                    .into_iter()
                                    .next()
                                    .map(|ip| ip.to_string())
                                else {
                                    continue;
                                };
                                let fp = info
                                    .get_property_val_str("fp")
                                    .unwrap_or_default()
                                    .to_owned();
                                let label = info
                                    .get_property_val_str("name")
                                    .unwrap_or_else(|| info.get_fullname())
                                    .to_owned();
                                let fullname = info.get_fullname().to_owned();
                                let peer = DiscoveredPeer {
                                    name: label,
                                    host: addr,
                                    port: info.get_port(),
                                    fingerprint: fp,
                                    transport: "wifi".into(),
                                };
                                let mut guard = peers_bg.lock().expect("peers lock poisoned");
                                if let Some(slot) = guard.iter_mut().find(|(f, p)| {
                                    *f == fullname || (p.host == peer.host && p.port == peer.port)
                                }) {
                                    *slot = (fullname, peer);
                                } else {
                                    guard.push((fullname, peer));
                                }
                            }
                            ServiceEvent::ServiceRemoved(_, fullname) => {
                                let mut guard = peers_bg.lock().expect("peers lock poisoned");
                                guard.retain(|(f, _)| *f != fullname);
                            }
                            _ => {}
                        }
                    }
                });
        }
        Self {
            daemon: Some(daemon),
            peers,
        }
    }

    /// Advertise this instance as an OpenCam v2 server on the local network.
    pub fn advertise(&self, name: &str, port: u16, fingerprint: &str) -> Result<()> {
        let Some(daemon) = &self.daemon else {
            bail!("mDNS daemon unavailable");
        };
        let ip = local_ipv4_addrs()
            .into_iter()
            .next()
            .map(|(ip, _)| ip)
            .unwrap_or_else(|| "127.0.0.1".into());
        let host_name = format!("{}.local.", name.replace(' ', "-").to_ascii_lowercase());
        let props = [("fp", fingerprint), ("name", name)];
        let info = ServiceInfo::new(MDNS_SERVICE, name, &host_name, &ip, port, &props[..])?;
        daemon.register(info)?;
        Ok(())
    }

    /// Snapshot of currently discovered peers.
    #[must_use]
    pub fn snapshot(&self) -> Vec<DiscoveredPeer> {
        self.peers
            .lock()
            .expect("peers lock poisoned")
            .iter()
            .map(|(_, p)| p.clone())
            .collect()
    }
}

impl Drop for Discovery {
    fn drop(&mut self) {
        if let Some(daemon) = self.daemon.take() {
            let _ = daemon.shutdown();
        }
    }
}

/// Check whether an Android phone with USB debugging is currently plugged in over `adb`.
#[must_use]
pub fn detect_adb_usb_device() -> Option<String> {
    let out = Command::new("adb").args(["devices", "-l"]).output().ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines().skip(1) {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() >= 2 && parts[1] == "device" {
            let model = parts
                .iter()
                .find_map(|p| p.strip_prefix("model:"))
                .map(|m| m.replace('_', " "))
                .unwrap_or_else(|| parts[0].to_owned());
            return Some(model);
        }
    }
    None
}

/// Forward a local port to a USB-connected Android phone over `adb`.
pub fn setup_adb_usb(local_port: u16, remote_port: u16) -> Result<String> {
    let out = Command::new("adb")
        .args([
            "forward",
            &format!("tcp:{local_port}"),
            &format!("tcp:{remote_port}"),
        ])
        .output()
        .context("running `adb forward` — is Android platform-tools installed?")?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        bail!("adb forward failed: {}", stderr.trim());
    }
    Ok(format!("127.0.0.1:{local_port}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairing_link_round_trip() {
        let link = PairingLink {
            host: "100.88.12.5".into(),
            port: 4938,
            fingerprint: "deadbeef".repeat(8),
            token: "abc123".into(),
            name: "Nothing-Phone-2".into(),
            alt_hosts: vec!["192.168.1.42".into()],
        };
        let uri = link.to_uri();
        let parsed = PairingLink::parse(&uri).expect("parse uri");
        assert_eq!(parsed, link);
    }
}
