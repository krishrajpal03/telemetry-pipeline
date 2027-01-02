# ADR-007: Ingress and TLS Management

- **Status:** Accepted
- **Date:** 2026-12-29
- **Author:** Krish (maintainer review pending)

## Context
Provide a trusted-user demo on a custom domain without exposing Streamlit, Redpanda or TimescaleDB directly.

## Decision Drivers
Trusted TLS, WebSocket compatibility, restricted access, predictable renewal and low operational cost.

## Considered Options
- Direct Streamlit exposure: minimal setup, insufficient access controls.
- Host Nginx with Certbot: independent lifecycle and explicit configuration; manual host management.
- Managed load balancer or identity-aware proxy: stronger managed features, additional cost or integration.

## Decision
Cloudflare DNS-only A record points to the Elastic IP. Host Nginx terminates TLS 1.2/1.3, applies Basic Auth to the HTTPS virtual host and proxies to loopback port 8501. Strip Authorization upstream; preserve WebSocket upgrade headers. HTTP serves ACME HTTP-01 challenges and redirects other paths. Reject unknown default HTTP hosts and unknown TLS SNI. Use Certbot webroot, ECDSA and systemd timer with validated reload deploy hook. Store bcrypt cost-10 credentials outside repository, root:www-data 0640 in directory 0750.

## Consequences
No plaintext authentication challenge; trusted certificate and interactive dashboard. Basic Auth is shared access, not per-user authorization. DNS-only Cloudflare does not provide WAF or traffic proxy protection. No rate limiting; host is a single failure domain. The .dev browser HSTS preload does not prevent ACME HTTP-01 validation.

## Mitigation and Follow-up
Keep credentials unique and private; monitor logs and expiry; restrict ingress if compromise suspected. Add rate limiting and stronger application/database security in follow-up tasks.

## Validation
Local HTTPS 401 without credentials, 200 with credentials, WebSocket 101, unknown SNI rejected. Public HTTP 301, missing/wrong credentials 401, interactive browser charts and backend port isolation observed from WSL. Staging renewal and deploy hook succeeded; actual unattended production renewal pending.

## References
- [Runbook](../deployment/aws-ec2-runbook.md)
- [Nginx configuration](../../infra/nginx/telemetry.conf)
- [Certbot documentation](https://eff-certbot.readthedocs.io/)

## Subsequent decision — 2027-01-02

Task 014c introduced Nginx request and connection limiting.

Task 020 enabled anonymous HTTPS access following explicit
approval and production security verification.

Basic Authentication is retained as an emergency restriction
mechanism rather than the normal public access policy.

TLS termination, WebSocket support, Authorization header stripping,
ACME renewal and backend port isolation remain unchanged.

The single-host architecture and DNS-only Cloudflare configuration
still do not provide managed WAF protection or high availability.

See the [public launch release record](../releases/2027-01-02-public-launch.md).
