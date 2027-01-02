# Security Vulnerability Exceptions

## Exception Policy

Known dependency vulnerabilities must be remediated wherever a compatible security fix is available.

Temporary exceptions may be accepted when:

- No compatible security fix is available.
- Application-specific exposure has been assessed.
- The residual risk is considered acceptable.
- The exception has a defined owner, review date and expiration date.
- The exception is limited to the affected vulnerability and service.

Exceptions must not disable security scanning for unrelated vulnerabilities.

## Active Exceptions

None.

## Resolved Exceptions

### CVE-2026-137940 — Pillow

| Field | Details |
|---|---|
| Vulnerability ID | CVE-2026-137940 |
| Package | Pillow |
| Affected version | 13.0.0 |
| Affected service | Streamlit Dashboard |
| Scan scope | Production and development dependencies |
| Impact | Denial of service |
| Status | Remediated in source and production |
| Date accepted | 2026-12-28 |
| Review date | 2027-01-04 |
| Expiration date | 2027-01-11 |
| Owner | Repository maintainer |

#### Original Justification

Pillow is a required dependency of Streamlit and cannot be removed without affecting the dashboard's dependency requirements.

No fixed release was available in the configured package index at the time of assessment.

#### Exposure Assessment

The vulnerability affects Pillow's ImageMath functionality.

Repository source inspection found no direct usage of ImageMath or Pillow APIs. No exploitable execution path has been identified in the application.

Indirect exposure through framework dependencies has not been conclusively ruled out.

#### Original Risk Acceptance

The residual denial-of-service risk is temporarily accepted while awaiting a compatible security fix.

Only this specific vulnerability is excluded from the dashboard's dependency audits. All other vulnerability findings remain blocking.

#### Original Remediation Plan

- Monitor upstream Pillow security advisories and releases.
- Upgrade Pillow when a compatible fixed version becomes available.
- Verify dependency compatibility.
- Run dashboard unit and integration tests.
- Rebuild and scan the dashboard container image.
- Remove the vulnerability exception.
- Re-run dependency audits without exclusions.

#### References

- https://nvd.nist.gov/vuln/detail/CVE-2026-137940
- https://github.com/python-pillow/Pillow/security/advisories/GHSA-rr9w-vmjp-9cg9

#### Remediation Evidence — 2027-01-02

- Upstream advisory identifies Pillow 13.1.0 as the patched version.
- Updated the dashboard dependency pin from 13.0.0 to 13.1.0.
- Verified compatibility using Python 3.11.18.
- Dependency consistency check passed.
- All 56 dashboard unit tests passed.
- Production and development dependency audits passed using
  pip-audit 2.10.1 without vulnerability exclusions.
- Removed the temporary vulnerability exclusion and expiration
  logic from the CI security workflow.

Production remediation completed on 2027-01-02.

- Pull request #22 merged successfully.
- Main branch CI run 53336865706 passed.
- Patched dashboard image published to GHCR.
- Pillow 13.1.0 verified before and after production deployment.
- All seven protected container identities remained unchanged.
- Dashboard health and browser regression checks passed.
- Anonymous access enabled only after production remediation.
- No active dependency vulnerability exception remains.

Production dashboard image:

`ghcr.io/krishrajpal03/telemetry-pipeline-dashboard@sha256:e3234285e0798439f26366d9e0161cc814e78d1c55340eacc9257e905deec7f2`
