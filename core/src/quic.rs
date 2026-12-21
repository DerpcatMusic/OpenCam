//! QUIC (TLS 1.3) transport with pinned ECDSA fingerprints and zero head-of-line blocking.
//!
//! Each video frame rides an independent unidirectional QUIC stream (or unreliable datagram when
//! small enough), while JSON controls/telemetry share a dedicated bidirectional stream.

use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;

use anyhow::{Context, Result, bail, ensure};
use bytes::Bytes;
use quinn::{ClientConfig, Connection, Endpoint, ServerConfig, TransportConfig};
use rcgen::{CertifiedKey, generate_simple_self_signed};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, ServerName, UnixTime};
use rustls::{DigitallySignedStruct, SignatureScheme};
use sha2::{Digest, Sha256};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

use crate::proto::{ALPN, ControlMessage, FRAME_HEADER_LEN, FrameHeader, MAX_FRAME_BYTES};

/// Generated ephemeral self-signed identity for a QUIC peer.
#[derive(Debug, Clone)]
pub struct Identity {
    pub cert_der: Vec<u8>,
    pub key_der: Vec<u8>,
    /// Lowercase hex SHA-256 digest of `cert_der` used for QR/mDNS pinning.
    pub fingerprint: String,
}

impl Identity {
    /// Generate a fresh ECDSA self-signed certificate and SHA-256 fingerprint.
    pub fn generate(common_name: &str) -> Result<Self> {
        let CertifiedKey { cert, key_pair } =
            generate_simple_self_signed(vec![common_name.to_owned(), "localhost".to_owned()])
                .context("generating self-signed QUIC identity")?;
        let cert_der = cert.der().to_vec();
        let key_der = key_pair.serialize_der();
        let fingerprint = sha256_hex(&cert_der);
        Ok(Self {
            cert_der,
            key_der,
            fingerprint,
        })
    }
}

/// Lowercase hex SHA-256 digest helper.
#[must_use]
pub fn sha256_hex(bytes: &[u8]) -> String {
    let digest = Sha256::digest(bytes);
    let mut out = String::with_capacity(64);
    for b in digest {
        use std::fmt::Write as _;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

/// Build a low-latency QUIC transport config tuned for live video streaming.
fn transport_config() -> Arc<TransportConfig> {
    let mut cfg = TransportConfig::default();
    cfg.keep_alive_interval(Some(Duration::from_secs(2)));
    cfg.max_idle_timeout(Some(
        Duration::from_secs(8)
            .try_into()
            .expect("8s fits in VarInt"),
    ));
    cfg.datagram_receive_buffer_size(Some(2 * 1024 * 1024));
    cfg.datagram_send_buffer_size(2 * 1024 * 1024);
    cfg.max_concurrent_uni_streams(256u32.into());
    cfg.max_concurrent_bidi_streams(16u32.into());
    Arc::new(cfg)
}

fn ring_provider() -> Arc<rustls::crypto::CryptoProvider> {
    #[expect(
        deprecated,
        reason = "ring avoids aws-lc-rs CMake/Go cross-compile dependencies for Android/iOS"
    )]
    Arc::new(rustls::crypto::ring::default_provider())
}

/// Bind a QUIC server endpoint on `port` (pass `0` for an OS-assigned port).
pub fn bind_server(port: u16, identity: &Identity) -> Result<(Endpoint, SocketAddr)> {
    let certs = vec![CertificateDer::from(identity.cert_der.clone())];
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(identity.key_der.clone()));
    let mut tls = rustls::ServerConfig::builder_with_provider(ring_provider())
        .with_safe_default_protocol_versions()?
        .with_no_client_auth()
        .with_single_cert(certs, key)?;
    tls.alpn_protocols = vec![ALPN.to_vec()];

    let quic_tls = quinn::crypto::rustls::QuicServerConfig::try_from(tls)?;
    let mut server_cfg = ServerConfig::with_crypto(Arc::new(quic_tls));
    server_cfg.transport_config(transport_config());

    let bind_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), port);
    let endpoint = Endpoint::server(server_cfg, bind_addr)
        .with_context(|| format!("binding QUIC server on {bind_addr}"))?;
    let local_addr = endpoint.local_addr()?;
    Ok((endpoint, local_addr))
}

/// Connect a QUIC client to `addr`, pinning the server certificate SHA-256 when `expected_fingerprint` is non-empty.
pub async fn connect_client(
    addr: SocketAddr,
    expected_fingerprint: Option<&str>,
) -> Result<(Endpoint, Connection)> {
    let verifier = Arc::new(PinnedCertVerifier {
        expected_fingerprint: expected_fingerprint
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_ascii_lowercase),
    });

    let mut tls = rustls::ClientConfig::builder_with_provider(ring_provider())
        .with_safe_default_protocol_versions()?
        .dangerous()
        .with_custom_certificate_verifier(verifier)
        .with_no_client_auth();
    tls.alpn_protocols = vec![ALPN.to_vec()];

    let quic_tls = quinn::crypto::rustls::QuicClientConfig::try_from(tls)?;
    let mut client_cfg = ClientConfig::new(Arc::new(quic_tls));
    client_cfg.transport_config(transport_config());

    let bind_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), 0);
    let mut endpoint = Endpoint::client(bind_addr)?;
    endpoint.set_default_client_config(client_cfg);

    let conn = tokio::time::timeout(
        Duration::from_secs(4),
        endpoint.connect(addr, "opencam.local")?,
    )
    .await
    .context("QUIC connect timed out")?
    .context("QUIC handshake failed")?;

    Ok((endpoint, conn))
}

/// Send one video frame over an independent unidirectional QUIC stream (zero HOL blocking between frames).
/// Keyframes and codec configuration packets always use reliable streams; small non-keyframe
/// uncompressed/delta packets can use QUIC datagrams when MTU permits.
pub async fn send_video_frame(
    conn: &Connection,
    header: &FrameHeader,
    payload: &[u8],
) -> Result<()> {
    ensure!(
        payload.len() == header.payload_len as usize,
        "payload length mismatch"
    );
    let is_critical = (header.flags & crate::proto::flags::KEYFRAME) != 0
        || matches!(
            header.codec,
            crate::proto::Codec::H264 | crate::proto::Codec::Hevc | crate::proto::Codec::Av1
        );
    let total = FRAME_HEADER_LEN + payload.len();
    if !is_critical
        && let Some(max_dgram) = conn.max_datagram_size()
        && total <= max_dgram
    {
        let mut buf = Vec::with_capacity(total);
        buf.extend_from_slice(&header.to_bytes());
        buf.extend_from_slice(payload);
        if conn.send_datagram(Bytes::from(buf)).is_ok() {
            return Ok(());
        }
    }

    let mut stream = conn.open_uni().await?;
    stream.write_all(&header.to_bytes()).await?;
    stream.write_all(payload).await?;
    stream.finish()?;
    Ok(())
}

/// Receive one video frame from either a unidirectional QUIC stream or a QUIC datagram.
pub async fn recv_video_frame(conn: &Connection) -> Result<(FrameHeader, Vec<u8>)> {
    tokio::select! {
        uni = conn.accept_uni() => {
            let mut stream = uni.context("video stream closed")?;
            let mut hdr_buf = [0u8; FRAME_HEADER_LEN];
            stream.read_exact(&mut hdr_buf).await?;
            let hdr = FrameHeader::from_bytes(&hdr_buf)?;
            let mut payload = vec![0u8; hdr.payload_len as usize];
            stream.read_exact(&mut payload).await?;
            Ok((hdr, payload))
        }
        dgram = conn.read_datagram() => {
            let bytes = dgram.context("datagram channel closed")?;
            let hdr = FrameHeader::from_bytes(&bytes)?;
            ensure!(
                bytes.len() == FRAME_HEADER_LEN + hdr.payload_len as usize,
                "datagram frame size mismatch"
            );
            Ok((hdr, bytes[FRAME_HEADER_LEN..].to_vec()))
        }
    }
}

/// Write one length-prefixed JSON control message onto a QUIC stream.
pub async fn write_control<W: AsyncWriteExt + Unpin>(
    writer: &mut W,
    msg: &ControlMessage,
) -> Result<()> {
    let json = serde_json::to_vec(msg)?;
    ensure!(json.len() <= 64 * 1024, "control message too large");
    writer.write_all(&(json.len() as u32).to_be_bytes()).await?;
    writer.write_all(&json).await?;
    Ok(())
}

/// Read one length-prefixed JSON control message from a QUIC stream.
pub async fn read_control<R: AsyncReadExt + Unpin>(reader: &mut R) -> Result<ControlMessage> {
    let mut len_buf = [0u8; 4];
    reader.read_exact(&mut len_buf).await?;
    let len = u32::from_be_bytes(len_buf) as usize;
    ensure!(len > 0 && len <= 64 * 1024, "invalid control length {len}");
    let mut buf = vec![0u8; len];
    reader.read_exact(&mut buf).await?;
    let _ = MAX_FRAME_BYTES; // keep proto constants wired
    Ok(serde_json::from_slice(&buf)?)
}

#[derive(Debug)]
struct PinnedCertVerifier {
    expected_fingerprint: Option<String>,
}

impl ServerCertVerifier for PinnedCertVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, rustls::Error> {
        if let Some(expected) = &self.expected_fingerprint {
            let actual = sha256_hex(end_entity.as_ref());
            if actual != *expected {
                return Err(rustls::Error::General(format!(
                    "certificate fingerprint mismatch: expected {expected}, got {actual}"
                )));
            }
        }
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            dss,
            &ring_provider().signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &ring_provider().signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        ring_provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}

/// Ensure a port value is valid for connection.
pub fn parse_addr(host: &str, port: u16) -> Result<SocketAddr> {
    if host.trim().is_empty() {
        bail!("host is empty");
    }
    let ip: IpAddr = host
        .trim()
        .parse()
        .with_context(|| format!("invalid IP address '{host}'"))?;
    Ok(SocketAddr::new(ip, port))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proto::{Codec, flags};

    #[tokio::test]
    async fn quic_pinned_video_and_control_round_trip() {
        let id = Identity::generate("opencam-test").expect("identity");
        let (server_ep, addr) = bind_server(0, &id).expect("server");
        let connect_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), addr.port());

        let server_task = tokio::spawn(async move {
            let incoming = server_ep.accept().await.expect("incoming");
            let conn = incoming.await.expect("conn");
            let (mut send, mut recv) = conn.accept_bi().await.expect("bidi");
            let msg = read_control(&mut recv).await.expect("control");
            write_control(&mut send, &msg).await.expect("echo");

            let payload = vec![0xABu8; 4096];
            let hdr = FrameHeader {
                codec: Codec::H264,
                flags: flags::KEYFRAME,
                rotation: 0,
                seq: 7,
                pts_us: 99_000,
                width: 1280,
                height: 720,
                payload_len: payload.len() as u32,
            };
            send_video_frame(&conn, &hdr, &payload).await.expect("send");
            // Keep connection alive briefly for client read.
            tokio::time::sleep(Duration::from_millis(50)).await;
        });

        let (_client_ep, conn) = connect_client(connect_addr, Some(&id.fingerprint))
            .await
            .expect("client connect");
        let (mut send, mut recv) = conn.open_bi().await.expect("open bi");
        write_control(&mut send, &ControlMessage::Ping { sent_us: 1234 })
            .await
            .expect("ping");
        let echoed = read_control(&mut recv).await.expect("pong");
        assert!(matches!(echoed, ControlMessage::Ping { sent_us: 1234 }));

        let (hdr, data) = recv_video_frame(&conn).await.expect("frame");
        assert_eq!(hdr.seq, 7);
        assert_eq!(data.len(), 4096);
        assert_eq!(data[0], 0xAB);

        server_task.await.expect("server join");
    }

    #[tokio::test]
    async fn quic_rejects_wrong_fingerprint() {
        let id = Identity::generate("opencam-test").expect("identity");
        let (server_ep, addr) = bind_server(0, &id).expect("server");
        let connect_addr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), addr.port());

        let _server = tokio::spawn(async move {
            if let Some(inc) = server_ep.accept().await {
                let _ = inc.await;
            }
        });

        let bad_fp = "0".repeat(64);
        let res = connect_client(connect_addr, Some(&bad_fp)).await;
        assert!(res.is_err(), "mismatched fingerprint must be rejected");
    }
}
