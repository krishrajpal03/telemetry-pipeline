# Production Release — Public Launch

## Release information

- Date: 2027-01-02
- Final evidence captured: 18:29:34 UTC
- Environment: AWS EC2, ap-south-1
- Instance type: t3a.medium
- Storage: 30 GiB gp3
- Public endpoint: https://telemetry.krishrajpal.dev
- Database migration revision: 0003
- Deployment strategy: Incremental, digest-pinned deployment
- Status: Public launch verified

## Relevant pull requests

| PR | Purpose |
|---|---|
| #18 | Public dashboard and container security hardening |
| #19 | Device status recovery |
| #20 | Production monitoring |
| #21 | Recruiter-facing dashboard and telemetry freshness |
| #22 | Pillow vulnerability remediation |

## CI evidence

| Main revision | GitHub Actions run |
|---|---|
| 62ca451 | 53329344274 |
| 62ec1e1 | 53333069576 |
| f7dc3a4 | 53336865706 |

All three main-branch CI runs completed successfully.

## Effective production image manifest

Registry prefix:

`ghcr.io/krishrajpal03/telemetry-pipeline-`

| Image suffix | SHA-256 digest |
|---|---|
| redpanda-console | `729a52176d8b3a56ffb54574a0556c7eeb59d94493e4f2b0b0b9bb705cab2cc0` |
| db-migrate | `54273b00b6a9255002a7c30dc66533f9f9fdf254a5eb916ae02a7cb8d246603f` |
| timescaledb | `42abfbe7a32e8a41a60f1a5b297a3e771794e4ed4b56fc68238813031d93f396` |
| redpanda | `c390de6731759e913e95200f4e45ea15edc11ef8e8ff0cd7c2887ef538e3caa8` |
| simulator | `4a564303eaecfbfb9c5f75aa36f8ead7f31ecfb4334d6feb9623611c790551d0` |
| consumer | `83ef27d0daa474d1b9152febdadcd2cd078eb96844b2e5b95683873673e2dee6` |
| dashboard | `e3234285e0798439f26366d9e0161cc814e78d1c55340eacc9257e905deec7f2` |

The redpanda-init service shares the Redpanda image.

This manifest records the effective deployed image set rather than
claiming that all services were rebuilt and redeployed from one commit.

## Configuration integrity

SHA-256 checksums captured from production:

| Configuration | Checksum |
|---|---|
| compose.prod.yml | `36618a64e5f1472c2429374addef53cf6cbcb242176e6baed6fdd12294d42354` |
| Nginx telemetry virtual host | `ec9a03075b1af640e918905bb425d25fcf9d8efea99385c29bd45ef41e3c04e3` |
| Nginx limits.conf | `5ee58621b7db165ecb3dad8edaffc85e6df3b56f255539e5c84f93be61ccb7d8` |

## Acceptance evidence

- Six long-running containers operational.
- Database and broker healthy.
- Migration and topic initialization containers exited successfully.
- Dashboard Pillow version: 13.1.0.
- Dashboard health endpoint returned ok over public HTTPS.
- Anonymous browser access verified.
- Three concurrent browser tabs functioning.
- Dashboard restarts: zero.
- Dashboard OOM killed: false.
- Nginx configuration validation passed.
- Database and broker ports not published externally.
- Dashboard and console bound to host loopback.
- Application containers run as non-root with capabilities dropped.
- CloudWatch agent and telemetry freshness timer active.
- UptimeRobot HTTPS monitor reports Up; email notifications configured.
- Authenticated Nginx rollback backup checksum verified.

## Resource snapshot

Post-launch observation:

| Metric | Observed value |
|---|---|
| Available host memory | 1.8 GiB |
| Available disk capacity | 8.5 GiB |
| Disk utilization | 70% |
| Dashboard memory | 133.4 MiB |
| Dashboard memory limit | 512 MiB |
| Dashboard CPU limit | 0.75 vCPU |
| Dashboard CPU utilization | 0.39% |
| Dashboard PID limit | 128 |

These observations represent a light workload, not a capacity benchmark.

## Launch and rollback

Public access was enabled through an Nginx configuration change.
Application containers, database schema and security groups were
not modified during the authentication transition.

An initial verification attempt returned HTTP 401 immediately after
the Nginx reload. Automatic rollback successfully restored
authentication. A subsequent attempt with bounded verification
retries succeeded. Reload convergence is the suspected cause;
the exact root cause was not independently established.

The authenticated configuration and password file remain available
on the production host for emergency access restriction.

## Outstanding limitations and follow-ups

- Single EC2 instance and storage failure domain.
- No verified database backup and restore exercise.
- No formal load test or penetration test.
- Full retention lifecycle and first expired chunk removal pending.
- Continue monitoring storage growth and AWS billing.
- UptimeRobot outage notification delivery not yet exercised.
- No guarantee of lossless ingestion or industrial safety.
- Public access is limited to synthetic demonstration data.
