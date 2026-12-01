use super::{ConnAuditPrimaryAuth, Connection, Subscriber};
use crate::paired_ipv6::server::{self, Device, DEVICE_WRITE};
use base::paired_ipv6::PORT;
use hbb_common::{
    anyhow::{bail, Context},
    sha2::{Digest, Sha256},
    sodiumoxide::{hex, utils::memcmp},
    ResultType,
};

impl Connection {
    pub(super) async fn send_paired_ipv6_addresses(&mut self) {
        if !self.authorized || self.lr.paired_ipv6.is_none() || !server::enabled() {
            return;
        }
        match server::info().and_then(|info| Ok(serde_json::to_string(&info)?)) {
            Ok(info) => {
                let mut misc = base::message_proto::Misc::new();
                misc.set_paired_ipv6_info(info);
                let mut message = base::message_proto::Message::new();
                message.set_misc(misc);
                self.send(message).await;
            }
            Err(err) => hbb_common::log::trace!("Paired IPv6 address update: {err}"),
        }
    }

    fn paired_ipv6_valid(&self) -> ResultType<()> {
        if !server::enabled()
            || self.stream.local_addr().port() != PORT
            || !self.stream.is_secured()
        {
            bail!("Paired device access is disabled or not encrypted");
        }
        let request = self
            .lr
            .paired_ipv6
            .as_ref()
            .context("Missing paired device credentials")?;
        if request.secret.len() != 32
            || self.lr.union.is_some()
            || !self.lr.os_login.username.is_empty()
        {
            bail!("Invalid paired desktop request");
        }
        if !crate::common::is_valid_untrusted_peer_id(&self.lr.my_id) {
            bail!("Invalid paired device ID");
        }
        Ok(())
    }

    fn paired_ipv6_token_valid(&self) -> ResultType<bool> {
        let request = self
            .lr
            .paired_ipv6
            .as_ref()
            .context("Missing paired device credentials")?;
        let devices = server::devices()?;
        let device = match devices.get(&self.lr.my_id) {
            Some(device) => device,
            None => return Ok(false),
        };
        let hash = hex::decode(&device.hash)
            .map_err(|_| hbb_common::anyhow::anyhow!("Invalid stored paired credential"))?;
        Ok(memcmp(&hash, &Sha256::digest(&request.secret)))
    }

    async fn paired_ipv6_login(&mut self) -> ResultType<bool> {
        self.paired_ipv6_valid()?;
        let enroll = self.lr.paired_ipv6.enroll;
        if enroll {
            if !server::local_peer(&self.ip) {
                bail!("First pairing requires the Mac's IPv4 local network");
            }
            let devices = server::devices()?;
            if devices.len() >= 32 && !devices.contains_key(&self.lr.my_id) {
                bail!("Too many paired devices; revoke paired devices on the Mac first");
            }
            self.try_start_cm(self.lr.my_id.clone(), self.lr.my_name.clone(), false);
            self.send_to_cm(crate::ipc::Data::PairedIpv6Request(self.inner.id()));
            self.send_login_error(crate::client::LOGIN_MSG_NO_PASSWORD_ACCESS)
                .await;
            return Ok(true);
        }
        if !self.paired_ipv6_token_valid()? {
            bail!("Paired device authorization was revoked; forget this Mac and pair again on the local network");
        }
        self.set_conn_audit_primary_auth(ConnAuditPrimaryAuth::PairedDevice);
        let keep_alive = self.send_logon_response_and_keep_alive().await;
        self.try_start_cm(
            self.lr.my_id.clone(),
            self.lr.my_name.clone(),
            self.authorized,
        );
        Ok(keep_alive)
    }

    pub(super) async fn handle_paired_ipv6_login(&mut self) -> Option<bool> {
        self.lr.paired_ipv6.as_ref()?;
        match self.paired_ipv6_login().await {
            Ok(keep_alive) => Some(keep_alive),
            Err(err) => {
                self.send_login_error(err).await;
                Some(false)
            }
        }
    }

    pub(super) fn paired_ipv6_info(&self) -> ResultType<Option<serde_json::Value>> {
        let request = match self.lr.paired_ipv6.as_ref() {
            Some(request) => request,
            None => return Ok(None),
        };
        self.paired_ipv6_valid()?;
        if request.enroll {
            if !server::local_peer(&self.ip) {
                bail!("First pairing requires the Mac's IPv4 local network");
            }
            let _write = DEVICE_WRITE.lock().unwrap();
            let mut devices = server::devices()?;
            if devices.len() >= 32 && !devices.contains_key(&self.lr.my_id) {
                bail!("Too many paired devices");
            }
            devices.insert(
                self.lr.my_id.clone(),
                Device {
                    hash: hex::encode(Sha256::digest(&request.secret)),
                },
            );
            server::store_devices(devices)?;
        } else if !self.paired_ipv6_token_valid()? {
            bail!("Paired device authorization was revoked");
        }
        Ok(Some(serde_json::to_value(server::info()?)?))
    }
}
