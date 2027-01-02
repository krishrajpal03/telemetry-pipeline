# Production Monitoring Runbook

## 1. Purpose

This runbook describes the monitoring architecture, alert thresholds, incident investigation procedures and recovery actions for the production telemetry pipeline.

The monitoring system is designed to detect infrastructure resource exhaustion, EC2 health failures, sustained CPU credit pressure, stale telemetry and failures within the monitoring system itself.

Monitoring provides visibility and notifications. It does not automatically restart application containers, delete data or resize infrastructure.

## 2. Production environment

| Component | Configuration |
|---|---|
| AWS region | ap-south-1 |
| EC2 instance type | t3a.medium |
| vCPU | 2 |
| Memory | 4 GiB |
| Root EBS volume | 30 GiB gp3 |
| Deployment | Docker Compose |
| Production directory | `/opt/telemetry-pipeline` |
| Compose file | `compose.prod.yml` |
| Environment file | `.env.prod` |
| Public endpoint | `https://telemetry.krishrajpal.dev` |
| Notification channels | Amazon SNS email and UptimeRobot email |

## 3. Monitoring architecture

```mermaid
flowchart LR
    SIM[Simulator] --> RP[Redpanda]
    RP --> CON[Consumer]
    CON --> DB[(TimescaleDB)]
    DB --> DASH[Streamlit Dashboard]

    HOST[EC2 Host] --> AGENT[CloudWatch Agent]
    TIMER[systemd Timer] --> MON[Freshness Monitor]
    MON -->|Read-only query via dashboard container| DB

    AGENT --> CW[CloudWatch Metrics]
    MON --> CW
    EC2[Native EC2 Metrics] --> CW

    CW --> ALARMS[CloudWatch Alarms]
    ALARMS --> SNS[Amazon SNS]
    SNS --> EMAIL[Operator Email]

    IAM[EC2 Instance Role] -.-> AGENT
    IAM -.-> MON
```

The CloudWatch Agent publishes host resource measurements.

A separate systemd timer executes the telemetry freshness monitor every minute.

Both monitoring components use temporary credentials obtained through the EC2 instance role. Static AWS access keys are not required on the production host.

## 4. Metrics

### Infrastructure metrics

Namespace: `CWAgent`

| Metric | Purpose |
|---|---|
| `disk_used_percent` | Root filesystem utilization |
| `disk_free` | Available filesystem capacity investigation |
| `mem_available_percent` | Available host memory |

Native EC2 metrics are obtained from the `AWS/EC2` namespace.

### Application metric

Namespace: `TelemetryPipeline/Production`

Metric: `TelemetryAgeSeconds`

The metric represents the age of the latest persisted telemetry timestamp relative to the database observation time.

It is not an end-to-end ingestion latency measurement.

The monitor publishes one non-negative freshness measurement per successful execution.

Invalid measurements and failed executions must not publish misleading healthy values.

The metric represents global pipeline freshness. It cannot independently detect an individual device that has stopped publishing while other devices remain active.

## 5. Alarm inventory

All alarm names use the prefix `telemetry-pipeline-prod-`.

| Alarm suffix | Condition | Evaluation |
|---|---|---|
| disk-warning | Disk utilization >= 80% | 3 of 3 one-minute periods |
| disk-critical | Disk utilization >= 90% | 2 of 2 one-minute periods |
| memory-pressure | Available memory <= 15% | 5 of 5 one-minute periods |
| ec2-status-failure | StatusCheckFailed >= 1 | 2 of 2 one-minute periods |
| cpu-surplus | CPUSurplusCreditBalance > 0 | 12 of 12 five-minute periods |
| host-monitoring-heartbeat | Missing host monitoring measurements | 5 of 5 one-minute periods |
| telemetry-freshness | Telemetry age >= 60 seconds | 2 of 2 one-minute periods |
| telemetry-monitoring-heartbeat | Missing freshness measurements | 3 of 3 one-minute periods |

Alarm and recovery notifications are delivered through the production SNS topic.

Missing-data detection may take longer than the nominal evaluation window because CloudWatch can retrieve older datapoints during alarm evaluation.

## 6. Initial incident investigation

Connect to the production EC2 instance using the authorized SSH identity.

Run:

```bash
date -u
uptime
free -h
df -h /
df -i /
```

Inspect the application:

```bash
cd /opt/telemetry-pipeline

docker compose \
    --env-file .env.prod \
    -f compose.prod.yml \
    ps -a

docker stats --no-stream
```

Inspect container restart and OOM information:

```bash
docker ps -q | while read -r container; do
    docker inspect "$container" \
        --format '{{.Name}} restart={{.RestartCount}} oom={{.State.OOMKilled}}'
done
```

Record the incident timestamp and relevant observations before making changes.

## 7. Disk utilization alerts

### Warning: 80%

Investigate filesystem growth and estimate remaining capacity.

```bash
df -B1 /
docker system df -v
journalctl --disk-usage
```

Review:

- TimescaleDB hypertable and index sizes.
- Retention job execution history.
- Redpanda topic retention and storage.
- Docker images and rollback requirements.
- Container and host log growth.

Before deploying a new release, require at least 5 GiB of available disk capacity and verify that the expected image download and extraction requirements fit within that headroom.

### Critical: 90%

Treat this as an urgent operational incident.

Pause nonessential deployments and investigate the cause of growth.

Consider increasing EBS capacity if retention and safe cleanup cannot provide sufficient headroom.

Do not blindly prune Docker images, delete database volumes, remove PostgreSQL WAL files or manually drop TimescaleDB chunks.

Preserve required rollback images and recovery options.

## 8. Memory pressure alerts

```bash
free -h
docker stats --no-stream

ps -eo pid,comm,rss,%mem \
    --sort=-rss | head -n 15

journalctl -k \
    --since "30 minutes ago" \
    --no-pager | grep -Ei 'oom|out of memory|killed process'
```

Investigate sustained memory consumption, container restarts and workload changes.

Use available memory rather than free memory alone when evaluating Linux memory pressure.

Do not restart all application services without identifying the affected component.

## 9. EC2 health and CPU credit alerts

Review the EC2 system and instance status checks.

For CPU credit pressure, inspect:

- CPUUtilization
- CPUCreditUsage
- CPUCreditBalance
- CPUSurplusCreditBalance
- CPUSurplusCreditsCharged

The production instance uses Unlimited CPU credit mode.

A depleted earned credit balance does not necessarily mean that the instance has stopped functioning. Sustained surplus credit consumption may indicate an undersized instance or unexpected workload and can lead to additional charges.

Investigate application CPU consumption before changing the instance type or credit configuration.

## 10. Stale telemetry alerts

Investigate the pipeline in data-flow order:

1. Simulator event generation.
2. Redpanda broker health and topic availability.
3. Consumer group membership and lag.
4. Consumer errors and database connectivity.
5. TimescaleDB ingestion and latest persisted timestamps.

Inspect bounded application logs:

```bash
cd /opt/telemetry-pipeline

docker compose \
    --env-file .env.prod \
    -f compose.prod.yml \
    logs --since 10m --tail 100 simulator consumer
```

Use the existing read-only database diagnostics and broker inspection procedures.

Do not reset consumer offsets or delete broker data as an initial recovery action.

## 11. Host monitoring heartbeat alerts

Inspect the CloudWatch Agent:

```bash
systemctl status amazon-cloudwatch-agent --no-pager

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -m ec2 -a status

journalctl \
    -u amazon-cloudwatch-agent \
    --since "30 minutes ago" \
    --no-pager
```

Inspect the agent log:

```bash
tail -n 100 \
    /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log
```

Investigate:

- Agent process availability.
- Configuration errors.
- EC2 instance role availability.
- CloudWatch publishing permissions.
- Network connectivity to AWS endpoints.

Do not broaden IAM permissions without establishing the actual cause of failure.

## 12. Application monitoring heartbeat alerts

Inspect the timer and service:

```bash
systemctl status telemetry-freshness.timer --no-pager

systemctl list-timers \
    telemetry-freshness.timer \
    --all --no-pager

systemctl show telemetry-freshness.service \
    -p Result \
    -p ExecMainStatus

journalctl \
    -u telemetry-freshness.service \
    --since "30 minutes ago" \
    --no-pager
```

A successful oneshot service normally becomes inactive after completing its execution.

The timer itself should remain active and enabled.

Investigate database connectivity, dashboard container availability, query failures, invalid measurements and AWS publishing errors.

If the timer has unexpectedly stopped:

```bash
sudo systemctl start telemetry-freshness.timer
```

A manual diagnostic execution can be performed using:

```bash
sudo systemctl start telemetry-freshness.service
```

Verify successful metric publication and automatic alarm recovery.

## 13. IAM security

The production monitoring role permits `cloudwatch:PutMetricData` only within the following namespaces:

- `CWAgent`
- `TelemetryPipeline/Production`

The role does not require permissions to modify alarms, publish SNS notifications, administer EC2 instances, retrieve application secrets or modify IAM resources.

CloudWatch alarm actions deliver notifications independently of the instance role.

Never print temporary AWS credentials, database passwords or complete production environment files during troubleshooting.

The freshness monitor uses the existing restricted dashboard database identity. This avoids introducing another database credential or exposing PostgreSQL through a host port.

The host monitoring service requires privileged Docker access to execute its database probe. Protect its script, systemd configuration and Docker socket access accordingly.

## 14. Cost safeguards

The monitoring configuration intentionally uses:

- Four custom metric time series.
- Eight standard-resolution CloudWatch alarms.
- One SNS notification topic.
- One-minute custom metric collection.
- Native EC2 basic monitoring.
- No CloudWatch Logs ingestion.
- No paid synthetic canaries.

The existing account-level monthly AWS budget is USD 20, with an actual-spend notification threshold above USD 15.

AWS Budgets provides notifications rather than a hard spending limit.

Review actual billing and applicable free-tier usage after 24–48 hours and again after seven days.

## 15. Operational follow-ups

- Verify external HTTPS outage notification delivery during a future maintenance window.
- Verify the TimescaleDB retention job removes eligible chunks when the first chunk reaches its retention cutoff.
- Observe filesystem utilization across a complete retention cycle.
- Review monitoring charges after billing data becomes available.
- Revalidate freshness monitoring after application deployments.
- Consider per-device freshness monitoring if global freshness proves insufficient.
- Consider a controlled stale-ingestion threshold test during a future maintenance window.

## 16. Configuration sources

The version-controlled monitoring configuration is maintained under:

```text
infra/monitoring/
scripts/provision_monitoring_iam.sh
scripts/provision_monitoring_sns.sh
scripts/provision_monitoring_alarms.sh
```

The installed freshness monitoring files are located at:

```text
/opt/telemetry-monitoring/publish_freshness.py
/etc/systemd/system/telemetry-freshness.service
/etc/systemd/system/telemetry-freshness.timer
```

Production configuration changes should be reflected in the repository to prevent undocumented configuration drift.

## Production monitoring validation — 2027-01-02

### Freshness measurement correction

During initial production monitoring validation, intermittent `ValueError` failures were observed in the freshness publisher.

A read-only investigation using the restricted dashboard database role reproduced a negative telemetry age of approximately -13.569 milliseconds.

The original query used `statement_timestamp()`, which represents the beginning of the SQL statement. Concurrent telemetry ingestion can result in a discrepancy between this observation time and the latest visible telemetry timestamp.

The corrected implementation retrieves the latest telemetry timestamp using a materialized CTE and calculates its age using `clock_timestamp()`.

The implementation continues to reject negative, non-finite and non-numeric measurements rather than publishing misleading healthy values.

A dedicated `InvalidTelemetryAgeError` provides credential-safe validation diagnostics.

Validation results:

- Compared both timestamp calculations across 100 real database observations.
- Passed all 15 monitoring unit tests.
- Passed repository-wide Ruff lint and formatting checks.
- Observed five consecutive successful scheduled production executions after the correction.
- Confirmed corresponding measurements in CloudWatch.
- No application container rebuild or restart was required.

The exact cause of the original historical exceptions could not be conclusively established because the original implementation logged only the exception type.

### Controlled monitoring interruption test

Two bounded monitoring interruption tests were conducted without deliberately interrupting telemetry ingestion.

The initial eight-minute interruption confirmed automatic timer restoration and missing-data detection by the freshness alarm. However, the heartbeat alarm did not transition to ALARM.

A second controlled interruption was conducted with automatic restoration scheduled in advance and a maximum planned duration of 15 minutes.

The following CloudWatch state transitions were observed:

| Timestamp (UTC) | Alarm | Transition |
|---|---|---|
| 16:46:25 | Telemetry freshness | OK → INSUFFICIENT_DATA |
| 16:47:40 | Telemetry monitoring heartbeat | OK → ALARM |
| 16:55:25 | Telemetry freshness | INSUFFICIENT_DATA → OK |
| 16:55:40 | Telemetry monitoring heartbeat | ALARM → OK |

The first recovered measurement recorded in the alarm evaluation was approximately 52.226 milliseconds.

The second test successfully demonstrated genuine missing-data detection and automatic alarm recovery without changing the alarm configuration.

CloudWatch may retrieve additional historical datapoints during alarm evaluation. The configured number of evaluation periods should therefore not be treated as a guaranteed maximum detection latency.

### Remaining validation and operational limitations

- Long-term freshness publisher reliability requires continued observation.
- Global telemetry freshness does not detect individual device outages.
- Actual ingestion interruption and host monitoring heartbeat failure tests remain separate validation scenarios.
- Independent external HTTPS monitoring was subsequently configured during Task 020.
- Long-term storage stability and actual retention-driven chunk removal remain subject to Task 016b follow-up.
- Actual monitoring costs should be reviewed after billing data becomes available.

### Final production restoration verification

At 17:00 UTC on January 2, 2027, the final production validation confirmed:

- Installed freshness publisher checksum matched the validated local implementation.
- The original publisher was preserved as a root-owned rollback file.
- Automatic monitoring restoration completed successfully at 16:54:21 UTC.
- Metric publication resumed at 16:54:22 UTC.
- Seven consecutive successful metric publications were observed following restoration.
- All eight CloudWatch alarms were in the OK state with notification actions enabled.
- Both heartbeat ALARM and OK transitions successfully executed their SNS notification actions.
- All six application containers remained running with unchanged start timestamps, zero recorded restarts and no reported OOM kills.
- Root filesystem utilization was 69%, with 8.8 GiB available.
- Available host memory was approximately 1.9 GiB.

The monitoring implementation and controlled failure tests did not require application container restarts, database schema changes or additional database permissions.

AWS-side notification execution was verified. End-recipient email receipt is a separate verification.

No further controlled monitoring interruptions were required before the public launch.

## Independent external HTTPS monitoring — Task 020

Configured on 2027-01-02 following the public launch.

| Setting | Configuration |
|---|---|
| Provider | UptimeRobot |
| Monitor type | HTTP(S) |
| Public service | https://telemetry.krishrajpal.dev |
| Notifications | Email enabled |
| Initial observed state | Up |

The external monitor operates independently of the EC2 instance
and its CloudWatch monitoring processes.

It complements infrastructure health, monitoring heartbeat
and telemetry freshness alarms.

### External availability incident

From a machine outside the production host:

```bash
curl -fsS --max-time 10 https://telemetry.krishrajpal.dev/_stcore/health
```

Expected response: ok.

If the check fails, investigate DNS, TLS, security groups,
Nginx availability and the dashboard container.

On the production host:

```bash
nginx -t
systemctl is-active nginx
curl -fsS --max-time 5 http://127.0.0.1:8501/_stcore/health
```

If loopback health succeeds but public HTTPS fails, investigate
the ingress and network path before restarting application services.

### Limitations

- HTTP availability does not prove telemetry freshness.
- HTTP availability does not prove WebSocket or chart functionality.
- A successful initial monitor check does not prove outage
  notification delivery.
- Authentication restoration may intentionally produce HTTP 401.
- External monitoring does not provide automatic failover.

A controlled external outage notification test remains a follow-up.
Do not deliberately interrupt the public dashboard merely to
repeat previously completed infrastructure monitoring tests.
