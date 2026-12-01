use crate::message_proto::{message, Message, PublicKey};
use hbb_common::{
    anyhow::{anyhow, bail, Context},
    protobuf::Message as _,
    rendezvous_proto::IdPk,
    sodiumoxide::{
        crypto::{box_, secretbox, sign},
        hex,
    },
    tcp, timeout, ResultType, Stream,
};
use serde_derive::{Deserialize, Serialize};
use std::net::{Ipv4Addr, Ipv6Addr};

pub const PORT: u16 = 21120;
pub use crate::config::keys::{
    OPTION_ALLOW_PAIRED_IPV6 as ALLOW, OPTION_PAIRED_IPV6_DISCOVERY as DISCOVERY,
    OPTION_PAIRED_IPV6_RECORD as RECORD,
};

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Discovery {
    pub id: String,
    pub name: String,
    pub public_key: String,
    pub port: u16,
    pub ipv4: Vec<Ipv4Addr>,
}

#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct AddressInfo {
    pub id: String,
    pub public_key: String,
    pub port: u16,
    pub ipv4: Vec<Ipv4Addr>,
    pub ipv6: Vec<Ipv6Addr>,
}

#[derive(Clone, Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Record {
    pub info: AddressInfo,
    pub secret: Vec<u8>,
}

pub fn public_key(value: &str) -> ResultType<sign::PublicKey> {
    let decoded = hex::decode(value).map_err(|_| anyhow!("Invalid paired device key"))?;
    sign::PublicKey::from_slice(&decoded).context("Invalid paired device key")
}

pub fn is_public_ipv6(ip: &Ipv6Addr) -> bool {
    (ip.segments()[0] & 0xe000) == 0x2000 && ip.segments()[0..2] != [0x2001, 0x0db8]
}

impl AddressInfo {
    pub fn validate(&self, expected_id: &str, expected_key: &str) -> ResultType<()> {
        if self.id != expected_id || self.public_key != expected_key || self.port != PORT {
            bail!("Paired device identity changed; pair again on the local network");
        }
        let _ = public_key(&self.public_key)?;
        if self.ipv4.len() > 8
            || self.ipv6.len() > 8
            || self.ipv4.iter().any(|ip| !ip.is_private())
            || self.ipv6.iter().any(|ip| !is_public_ipv6(ip))
        {
            bail!("Invalid paired device addresses");
        }
        Ok(())
    }
}

pub async fn authenticate(
    stream: &mut Stream,
    expected_id: &str,
    pinned_key: &str,
) -> ResultType<()> {
    stream.set_max_packet_length(64 * 1024);
    let bytes = timeout(3_000, stream.next())
        .await?
        .context("Paired device closed during handshake")??;
    let msg = Message::parse_from_bytes(&bytes)?;
    let signed = match msg.union {
        Some(message::Union::SignedId(signed)) => signed,
        _ => bail!("Paired device did not provide a signed identity"),
    };
    let verified = sign::verify(&signed.id, &public_key(pinned_key)?)
        .map_err(|_| anyhow!("Paired device identity verification failed"))?;
    let identity = IdPk::parse_from_bytes(&verified)?;
    if identity.id != expected_id || identity.kx_version == 0 {
        bail!("Paired device identity or encryption version mismatch");
    }
    let remote_pk =
        box_::PublicKey::from_slice(&identity.pk).context("Invalid paired device exchange key")?;
    let (local_pk, local_sk) = box_::gen_keypair();
    let key = secretbox::gen_key();
    let sealed = box_::seal(
        &key.0,
        &box_::Nonce([0; box_::NONCEBYTES]),
        &remote_pk,
        &local_sk,
    );
    let picked = tcp::kx_version_for(identity.kx_version);
    let mut response = Message::new();
    response.set_public_key(PublicKey {
        asymmetric_value: local_pk.0.to_vec().into(),
        symmetric_value: sealed.into(),
        kx_version: picked,
        ..Default::default()
    });
    timeout(3_000, stream.send(&response)).await??;
    stream.set_negotiated_key(
        key,
        true,
        &tcp::KxTranscript {
            initiator_pk: &local_pk.0,
            responder_pk: &remote_pk.0,
            advertised: identity.kx_version,
            picked,
        },
    )?;
    if !stream.is_secured() {
        bail!("Paired connection requires encryption");
    }
    stream.set_max_packet_length(usize::MAX);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::{sodiumoxide, tokio};

    #[test]
    fn saved_addresses_are_bound_to_the_device_identity() {
        let (pk, _) = sign::gen_keypair();
        let pin = hex::encode(pk.0);
        let mut info = AddressInfo {
            id: "123456789".into(),
            public_key: pin.clone(),
            port: PORT,
            ipv4: vec!["192.168.1.10".parse().unwrap()],
            ipv6: vec!["2408:1234::1".parse().unwrap()],
        };
        assert!(info.validate("123456789", &pin).is_ok());
        assert!(info.validate("987654321", &pin).is_err());
        info.ipv6 = vec!["fe80::1".parse().unwrap()];
        assert!(info.validate("123456789", &pin).is_err());
    }

    #[tokio::test]
    async fn pinned_handshake_encrypts_traffic_and_rejects_another_identity() {
        sodiumoxide::init().unwrap();
        for (address, valid) in [("127.0.0.1:0", true), ("[::1]:0", true), ("[::1]:0", false)] {
            let listener = tokio::net::TcpListener::bind(address).await.unwrap();
            let addr = listener.local_addr().unwrap();
            let (pk, sk) = sign::gen_keypair();
            let (other_pk, _) = sign::gen_keypair();
            let server = tokio::spawn(async move {
                let (socket, _) = listener.accept().await.unwrap();
                let local = socket.local_addr().unwrap();
                let mut stream = Stream::from(socket, local);
                let (exchange_pk, exchange_sk) = box_::gen_keypair();
                let mut hello = Message::new();
                hello.set_signed_id(crate::message_proto::SignedId {
                    id: sign::sign(
                        &IdPk {
                            id: "123456789".into(),
                            pk: exchange_pk.0.to_vec().into(),
                            kx_version: tcp::KX_VERSION_LATEST,
                            ..Default::default()
                        }
                        .write_to_bytes()
                        .unwrap(),
                        &sk,
                    )
                    .into(),
                    ..Default::default()
                });
                stream.send(&hello).await.unwrap();
                if !valid {
                    return;
                }
                let msg =
                    Message::parse_from_bytes(&stream.next().await.unwrap().unwrap()).unwrap();
                let reply = match msg.union {
                    Some(message::Union::PublicKey(key)) => key,
                    _ => panic!("missing exchange key"),
                };
                let key = tcp::Encrypt::decode(
                    &reply.symmetric_value,
                    &reply.asymmetric_value,
                    &exchange_sk,
                )
                .unwrap();
                stream
                    .set_negotiated_key(
                        key,
                        false,
                        &tcp::KxTranscript {
                            initiator_pk: &reply.asymmetric_value,
                            responder_pk: &exchange_pk.0,
                            advertised: tcp::KX_VERSION_LATEST,
                            picked: reply.kx_version,
                        },
                    )
                    .unwrap();
                stream.send(&Message::new()).await.unwrap();
                assert!(Message::parse_from_bytes(&stream.next().await.unwrap().unwrap()).is_ok());
            });
            let socket = tokio::net::TcpStream::connect(addr).await.unwrap();
            let local = socket.local_addr().unwrap();
            let mut client = Stream::from(socket, local);
            let pin = hex::encode(if valid { pk.0 } else { other_pk.0 });
            let result = authenticate(&mut client, "123456789", &pin).await;
            assert_eq!(result.is_ok(), valid);
            if valid {
                assert!(client.is_secured());
                assert!(Message::parse_from_bytes(&client.next().await.unwrap().unwrap()).is_ok());
                client.send(&Message::new()).await.unwrap();
            }
            server.await.unwrap();
        }
    }
}
