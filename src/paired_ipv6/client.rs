use base::{
    message_proto::{message, Message, PairedIpv6, PeerInfo},
    paired_ipv6::{self, AddressInfo, Discovery, Record, DISCOVERY, RECORD},
};
use hbb_common::{
    anyhow::{bail, Context},
    config::{self, PeerConfig},
    futures::{stream::FuturesUnordered, StreamExt},
    password_security,
    rendezvous_proto::ConnType,
    sodiumoxide::{hex, randombytes},
    tcp::FramedStream,
    ResultType, Stream,
};
use std::{
    collections::HashMap,
    net::{IpAddr, Ipv4Addr, SocketAddr},
    sync::RwLock,
};

lazy_static::lazy_static! {
    static ref NEARBY: RwLock<Vec<Discovery>> = Default::default();
}

#[derive(Clone, Default)]
pub(crate) struct Session {
    record: Record,
    enroll: bool,
}

fn local_ipv4(ip: Ipv4Addr) -> bool {
    use hbb_common::libc;

    if !ip.is_private() {
        return false;
    }
    let mut interfaces = std::ptr::null_mut();
    unsafe {
        // default-net's Apple implementation uses macOS-only SystemConfiguration symbols.
        if libc::getifaddrs(&mut interfaces) != 0 {
            hbb_common::throttled_log!(
                std::time::Duration::from_secs(30),
                warn,
                "Cannot enumerate pairing interfaces: {}",
                std::io::Error::last_os_error()
            );
            return false;
        }
        let mut current = interfaces;
        let mut found = false;
        while !current.is_null() {
            let interface = &*current;
            if !interface.ifa_addr.is_null()
                && !interface.ifa_netmask.is_null()
                && (*interface.ifa_addr).sa_family as i32 == libc::AF_INET
                && (*interface.ifa_netmask).sa_family as i32 == libc::AF_INET
            {
                let address = &*interface.ifa_addr.cast::<libc::sockaddr_in>();
                let mask = &*interface.ifa_netmask.cast::<libc::sockaddr_in>();
                let mask = u32::from_be(mask.sin_addr.s_addr);
                if (u32::from_be(address.sin_addr.s_addr) & mask) == (u32::from(ip) & mask) {
                    found = true;
                    break;
                }
            }
            current = interface.ifa_next;
        }
        libc::freeifaddrs(interfaces);
        found
    }
}

pub(crate) fn discovery(value: &str) -> ResultType<()> {
    if value.len() > 32 * 1024 {
        bail!("Too many discovered paired devices");
    }
    let mut found: Vec<Discovery> = serde_json::from_str(value)?;
    if found.len() > 32 {
        bail!("Too many discovered paired devices");
    }
    for peer in &mut found {
        peer.ipv4.retain(|ip| local_ipv4(*ip));
    }
    found.retain(|peer| {
        crate::common::is_valid_untrusted_peer_id(&peer.id)
            && peer.port == paired_ipv6::PORT
            && paired_ipv6::public_key(&peer.public_key).is_ok()
            && peer.name.len() <= 256
            && !peer.ipv4.is_empty()
            && peer.ipv4.len() <= 8
    });
    let mut peers = config::LanPeers::load().peers;
    for peer in &found {
        let addresses = peer
            .ipv4
            .iter()
            .map(|ip| (ip.to_string(), String::new()))
            .collect();
        if let Some(existing) = peers.iter_mut().find(|p| p.id == peer.id) {
            existing.ip_mac = addresses;
            existing.hostname = peer.name.clone();
            existing.online = true;
        } else {
            peers.push(config::DiscoveryPeer {
                id: peer.id.clone(),
                ip_mac: addresses,
                username: String::new(),
                hostname: peer.name.clone(),
                platform: "Mac OS".into(),
                online: true,
            });
        }
    }
    config::LanPeers::store(&peers);
    *NEARBY.write().unwrap() = found;
    Ok(())
}

pub(crate) fn handle_option(key: &str, value: &str) -> bool {
    if key != DISCOVERY {
        return false;
    }
    if let Err(err) = discovery(value) {
        hbb_common::throttled_log!(
            std::time::Duration::from_secs(30),
            warn,
            "Paired device discovery: {err}"
        );
    }
    true
}

fn load(config: &PeerConfig) -> ResultType<Option<Record>> {
    let stored = match config.options.get(RECORD) {
        Some(value) => value,
        None => return Ok(None),
    };
    let (plain, decrypted, _) = password_security::decrypt_str_or_original(stored, "00");
    if !decrypted {
        bail!("Cannot unlock paired device credentials; pair again on the local network");
    }
    let record: Record = serde_json::from_str(&plain)?;
    if record.secret.len() != 32 {
        bail!("Invalid paired device credentials");
    }
    Ok(Some(record))
}

pub(crate) async fn connect(
    id: &str,
    conn_type: ConnType,
    interface: &impl crate::client::Interface,
) -> ResultType<Option<(Stream, Vec<u8>, &'static str)>> {
    let lch = interface.get_lch();
    lch.write().unwrap().paired_ipv6 = None;
    if conn_type != ConnType::DEFAULT_CONN || interface.is_force_relay() || id.contains('@') {
        return Ok(None);
    }
    let saved = load(&lch.read().unwrap())?;
    let nearby = NEARBY.read().unwrap().iter().find(|p| p.id == id).cloned();
    let (record, enroll) = match (saved, nearby.as_ref()) {
        (Some(record), _) => {
            record.info.validate(id, &record.info.public_key)?;
            (record, false)
        }
        (None, Some(peer)) => (
            Record {
                info: AddressInfo {
                    id: id.into(),
                    public_key: peer.public_key.clone(),
                    port: peer.port,
                    ipv4: peer.ipv4.clone(),
                    ipv6: Vec::new(),
                },
                secret: randombytes::randombytes(32),
            },
            true,
        ),
        _ => return Ok(None),
    };
    let local_addresses = nearby
        .as_ref()
        .filter(|peer| peer.public_key == record.info.public_key)
        .map(|peer| peer.ipv4.as_slice())
        .unwrap_or(&record.info.ipv4);
    let ipv4: Vec<_> = local_addresses
        .iter()
        .copied()
        .filter(|ip| local_ipv4(*ip))
        .map(|ip| SocketAddr::new(IpAddr::V4(ip), record.info.port))
        .collect();
    let ipv6: Vec<_> = record
        .info
        .ipv6
        .iter()
        .copied()
        .map(|ip| SocketAddr::new(IpAddr::V6(ip), record.info.port))
        .collect();
    for candidates in [ipv4, ipv6] {
        let mut attempts = FuturesUnordered::new();
        for addr in candidates {
            attempts.push(async move {
                FramedStream::new(addr, None, 2_000)
                    .await
                    .map(|s| (s, addr))
            });
        }
        while let Some(attempt) = attempts.next().await {
            let (socket, addr) = match attempt {
                Ok(result) => result,
                Err(_) => continue,
            };
            let mut stream = Stream::Tcp(socket);
            paired_ipv6::authenticate(&mut stream, id, &record.info.public_key).await?;
            let pin = hex::decode(&record.info.public_key)
                .map_err(|_| hbb_common::anyhow::anyhow!("Invalid paired key"))?;
            lch.write().unwrap().paired_ipv6 = Some(Session { record, enroll });
            return Ok(Some((
                stream,
                pin,
                if addr.is_ipv6() {
                    "Paired IPv6"
                } else {
                    "Paired LAN"
                },
            )));
        }
    }
    if !enroll {
        hbb_common::log::info!(
            "Paired device addresses unavailable; trying the existing ID connection"
        );
    }
    Ok(None)
}

impl Session {
    pub(crate) fn login(&self, message: &mut Message) {
        if let Some(message::Union::LoginRequest(login)) = message.union.as_mut() {
            login.paired_ipv6 = Some(PairedIpv6 {
                secret: self.record.secret.clone().into(),
                enroll: self.enroll,
                ..Default::default()
            })
            .into();
        }
    }

    fn remember_info(
        &self,
        id: &str,
        info: &AddressInfo,
        config: &mut PeerConfig,
    ) -> ResultType<()> {
        info.validate(id, &self.record.info.public_key)?;
        let plain = serde_json::to_string(&Record {
            info: info.clone(),
            secret: self.record.secret.clone(),
        })?;
        let encrypted = password_security::encrypt_str_or_original(&plain, "00", 16 * 1024);
        if encrypted == plain || encrypted.is_empty() {
            bail!("Cannot protect paired device credentials");
        }
        config.options.insert(RECORD.into(), encrypted);
        Ok(())
    }
}

pub(crate) fn remember(
    interface: &impl crate::client::Interface,
    peer: &PeerInfo,
) -> ResultType<()> {
    if interface.get_lch().read().unwrap().paired_ipv6.is_none() {
        return Ok(());
    }
    let additions: HashMap<String, serde_json::Value> =
        serde_json::from_str(&peer.platform_additions)?;
    let info: AddressInfo = serde_json::from_value(
        additions
            .get("paired_ipv6")
            .context("Missing paired device addresses")?
            .clone(),
    )?;
    save_info(interface, info)
}

pub(crate) fn update_addresses(
    interface: &impl crate::client::Interface,
    info: &str,
) -> ResultType<()> {
    if info.len() > 16 * 1024 {
        bail!("Invalid paired device address update");
    }
    save_info(interface, serde_json::from_str(info)?)
}

fn save_info(interface: &impl crate::client::Interface, info: AddressInfo) -> ResultType<()> {
    let lch = interface.get_lch();
    let mut handler = lch.write().unwrap();
    if let Some(session) = &handler.paired_ipv6 {
        let mut config = handler.load_config();
        info.validate(handler.get_id(), &session.record.info.public_key)?;
        if session.record.info == info && config.options.contains_key(RECORD) {
            return Ok(());
        }
        session.remember_info(handler.get_id(), &info, &mut config)?;
        handler.save_config(config);
        if let Some(session) = &mut handler.paired_ipv6 {
            session.record.info = info;
        }
    }
    Ok(())
}
