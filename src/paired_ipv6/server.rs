use base::paired_ipv6::{self, AddressInfo, ALLOW, PORT};
use hbb_common::{
    anyhow::{bail, Context},
    config::{self, Config},
    log,
    sodiumoxide::{crypto::sign, hex},
    tcp, tokio, ResultType, Stream,
};
use serde_derive::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    net::{IpAddr, Ipv4Addr, Ipv6Addr},
    process::{Child, Command, Stdio},
    sync::Mutex,
    time::Duration,
};

#[derive(Clone, Default)]
struct Interfaces {
    ipv4: Vec<(Ipv4Addr, Ipv4Addr)>,
    ipv6: Vec<Ipv6Addr>,
}

#[derive(Serialize, Deserialize)]
pub(crate) struct Device {
    pub hash: String,
}

#[derive(Serialize, Deserialize)]
struct DeviceFile {
    devices: HashMap<String, Device>,
}

pub(crate) const REVOKE_REQUEST: &str = "revoke-paired-ipv6";

lazy_static::lazy_static! {
    static ref INTERFACES: Mutex<Interfaces> = Default::default();
    pub(crate) static ref DEVICE_WRITE: Mutex<()> = Default::default();
}

pub(crate) fn enabled() -> bool {
    Config::get_option(ALLOW) == "Y"
        && !config::option2bool("stop-service", &Config::get_option("stop-service"))
}

pub(crate) fn local_peer(ip: &str) -> bool {
    let ip = match ip.parse::<IpAddr>() {
        Ok(IpAddr::V4(ip)) => ip,
        Ok(IpAddr::V6(ip)) => match ip.to_ipv4_mapped() {
            Some(ip) => ip,
            None => return false,
        },
        _ => return false,
    };
    ip.is_private()
        && INTERFACES.lock().unwrap().ipv4.iter().any(|(local, mask)| {
            (u32::from(*local) & u32::from(*mask)) == (u32::from(ip) & u32::from(*mask))
        })
}

fn interfaces(output: &str) -> Interfaces {
    let mut result = Interfaces::default();
    let mut stable = Vec::new();
    let mut temporary = Vec::new();
    for block in output
        .split("\n")
        .fold(Vec::<String>::new(), |mut blocks, line| {
            if !line.starts_with(char::is_whitespace) {
                blocks.push(String::new());
            }
            if let Some(block) = blocks.last_mut() {
                block.push_str(line);
                block.push('\n');
            }
            blocks
        })
    {
        let name = block.split(':').next().unwrap_or_default();
        if !(name.starts_with("en") || name.starts_with("bridge"))
            || !block.contains("<UP,")
            || block.contains("status: inactive")
        {
            continue;
        }
        for line in block.lines() {
            let fields: Vec<_> = line.split_whitespace().collect();
            if fields.first() == Some(&"inet") {
                if let (Some(ip), Some(mask_at)) = (
                    fields.get(1).and_then(|s| s.parse::<Ipv4Addr>().ok()),
                    fields.iter().position(|s| *s == "netmask"),
                ) {
                    if let Some(mask) = fields
                        .get(mask_at + 1)
                        .and_then(|s| u32::from_str_radix(s.trim_start_matches("0x"), 16).ok())
                    {
                        if ip.is_private() {
                            result.ipv4.push((ip, mask.into()));
                        }
                    }
                }
            } else if fields.first() == Some(&"inet6")
                && !fields
                    .iter()
                    .any(|s| ["deprecated", "tentative", "duplicated"].contains(s))
            {
                if let Some(ip) = fields
                    .get(1)
                    .and_then(|s| s.split('%').next())
                    .and_then(|s| s.parse::<Ipv6Addr>().ok())
                    .filter(paired_ipv6::is_public_ipv6)
                {
                    let target = if fields.contains(&"temporary") {
                        &mut temporary
                    } else {
                        &mut stable
                    };
                    if !target.contains(&ip) {
                        target.push(ip);
                    }
                }
            }
        }
    }
    stable.extend(temporary);
    result.ipv6 = stable.into_iter().take(8).collect();
    result.ipv4.truncate(8);
    result
}

fn refresh() -> ResultType<()> {
    let output = Command::new("/sbin/ifconfig").output()?;
    if !output.status.success() {
        bail!("Cannot enumerate Mac network interfaces");
    }
    *INTERFACES.lock().unwrap() = interfaces(std::str::from_utf8(&output.stdout)?);
    Ok(())
}

pub(crate) fn info() -> ResultType<AddressInfo> {
    let (_, key) = Config::get_key_pair();
    if key.len() != sign::PUBLICKEYBYTES {
        bail!("Mac pairing identity unavailable");
    }
    let interfaces = INTERFACES.lock().unwrap().clone();
    Ok(AddressInfo {
        id: Config::get_id(),
        public_key: hex::encode(key),
        port: PORT,
        ipv4: interfaces.ipv4.into_iter().map(|(ip, _)| ip).collect(),
        ipv6: interfaces.ipv6,
    })
}

pub(crate) fn devices() -> ResultType<HashMap<String, Device>> {
    let path = Config::file().with_extension("paired-ipv6.json");
    let bytes = match std::fs::read(path) {
        Ok(bytes) => bytes,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(HashMap::new()),
        Err(err) => return Err(err.into()),
    };
    let stored: DeviceFile = serde_json::from_slice(&bytes)?;
    Ok(stored.devices)
}

pub(crate) fn revoke_devices() -> String {
    let _write = DEVICE_WRITE.lock().unwrap();
    match store_devices(HashMap::new()) {
        Ok(()) => String::new(),
        Err(err) => {
            log::error!("Cannot revoke paired devices: {err:#}");
            format!("Cannot revoke paired devices: {err}")
        }
    }
}

pub(crate) fn handle_ui_request(key: &str) -> Option<String> {
    if key != REVOKE_REQUEST {
        return None;
    }
    Some(match crate::ipc::get_config(REVOKE_REQUEST) {
        Ok(Some(result)) => result,
        Ok(None) => "Paired device revocation was not acknowledged".into(),
        Err(err) => format!("Cannot revoke paired devices: {err}"),
    })
}

pub(crate) fn store_devices(devices: HashMap<String, Device>) -> ResultType<()> {
    use std::{io::Write, os::unix::fs::OpenOptionsExt};
    let path = Config::file().with_extension("paired-ipv6.json");
    let scratch = path.with_extension("new");
    let stored = DeviceFile { devices };
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(true)
        .write(true)
        .mode(0o600)
        .open(&scratch)?;
    file.write_all(&serde_json::to_vec(&stored)?)?;
    file.sync_all()?;
    std::fs::rename(scratch, path)?;
    Ok(())
}

struct Bonjour(Child);
impl Drop for Bonjour {
    fn drop(&mut self) {
        if let Err(err) = self.0.kill() {
            log::debug!("Stopping paired device advertisement: {err}");
        }
        if let Err(err) = self.0.wait() {
            log::warn!("Waiting for paired device advertisement: {err}");
        }
    }
}

fn advertise() -> ResultType<Bonjour> {
    let info = info()?;
    let child = Command::new("/usr/bin/dns-sd")
        .args([
            "-R",
            &crate::whoami_hostname(),
            "_rustdesk-pair._tcp",
            "local.",
            &PORT.to_string(),
            "v=1",
            &format!("id={}", info.id),
            &format!("pk={}", info.public_key),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    Ok(Bonjour(child))
}

pub(crate) async fn serve(server: crate::server::ServerPtr) {
    let mut listener = None;
    let mut bonjour = None;
    let mut refresh_at = tokio::time::Instant::now();
    loop {
        if !enabled() {
            listener = None;
            bonjour = None;
            tokio::time::sleep(Duration::from_secs(1)).await;
            continue;
        }
        if listener.is_none() {
            match tcp::listen_any(PORT).await {
                Ok(socket) => {
                    listener = Some(socket);
                    refresh_at = tokio::time::Instant::now();
                }
                Err(err) => {
                    log::error!("Cannot open paired IPv6 port {PORT}: {err}");
                    tokio::time::sleep(Duration::from_secs(5)).await;
                    continue;
                }
            }
        }
        if tokio::time::Instant::now() >= refresh_at {
            match tokio::task::spawn_blocking(refresh).await {
                Ok(Ok(())) => {}
                Ok(Err(err)) => log::warn!("Paired IPv6 address refresh: {err}"),
                Err(err) => log::warn!("Paired IPv6 address refresh task: {err}"),
            }
            refresh_at = tokio::time::Instant::now() + Duration::from_secs(30);
            if let Some(Bonjour(child)) = &mut bonjour {
                match child.try_wait() {
                    Ok(None) => {}
                    _ => bonjour = None,
                }
            }
            if bonjour.is_none() && Config::get_option("enable-lan-discovery") != "N" {
                match advertise() {
                    Ok(child) => bonjour = Some(child),
                    Err(err) => log::warn!("Paired device Bonjour: {err}"),
                }
            }
        }
        if Config::get_option("enable-lan-discovery") == "N" {
            bonjour = None;
        }
        let socket = match listener.as_ref() {
            Some(socket) => socket,
            None => continue,
        };
        match tokio::time::timeout(Duration::from_secs(1), socket.accept()).await {
            Ok(Ok((socket, addr))) => {
                let server = server.clone();
                tokio::spawn(async move {
                    let result = async {
                        socket.set_nodelay(true)?;
                        let local = socket.local_addr()?;
                        let mut stream = Stream::from(socket, local);
                        let addr = hbb_common::try_into_v4(addr);
                        let id = server.write().unwrap().get_new_id();
                        let unauthorized = crate::server::admit_unauthorized(id, addr.ip()).context("Too many pending paired connections")?;
                        stream.set_max_packet_length(64 * 1024);
                        tokio::select! {
                            result = crate::server::identity_handshake(&mut stream, true) => result?,
                            _ = unauthorized.evicted() => bail!("Paired connection evicted"),
                        }
                        if !stream.is_secured() || !enabled() { bail!("Paired connections require encryption and an enabled service"); }
                        crate::server::Connection::start(addr, stream, id, std::sync::Arc::downgrade(&server), Default::default(), unauthorized).await;
                        Ok::<_, hbb_common::anyhow::Error>(())
                    }.await;
                    if let Err(err) = result {
                        log::trace!("Paired IPv6 connection: {err}");
                    }
                });
            }
            Ok(Err(err)) => {
                log::warn!("Paired IPv6 listener: {err}");
                listener = None;
                bonjour = None;
            }
            Err(_) => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stable_addresses_precede_temporary_and_exclude_other_interfaces() {
        let found = interfaces("en0: flags=8863<UP,BROADCAST,RUNNING> mtu 1500\n\tinet 192.168.1.10 netmask 0xffffff00\n\tinet6 2408:1::2 prefixlen 64 temporary\n\tinet6 2408:1::1 prefixlen 64 secured\n\tinet6 fe80::1 prefixlen 64\n\tinet6 2408:1::3 prefixlen 64 deprecated\n\tstatus: active\nutun0: flags=8051<UP,POINTOPOINT> mtu 1500\n\tinet6 2408:2::1 prefixlen 64\n");
        assert_eq!(
            found.ipv6,
            vec![
                "2408:1::1".parse::<Ipv6Addr>().unwrap(),
                "2408:1::2".parse().unwrap()
            ]
        );
        assert_eq!(found.ipv4.len(), 1);
    }
}
