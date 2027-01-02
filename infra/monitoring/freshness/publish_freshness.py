"""Publish persisted telemetry freshness to Amazon CloudWatch."""

import json
import math
import subprocess
import sys
import urllib.request

PRODUCTION_DIR = "/opt/telemetry-pipeline"
AWS_REGION = "ap-south-1"
NAMESPACE = "TelemetryPipeline/Production"
METRIC_NAME = "TelemetryAgeSeconds"

IMDS_URL = "http://169.254.169.254"

# Executed inside the dashboard container.
QUERY_SCRIPT = """
import os
from contextlib import closing

import psycopg2

if os.environ.get("POSTGRES_USER") != "pipeline_dashboard":
    raise RuntimeError("Unexpected database role")

with closing(
    psycopg2.connect(
        host=os.environ["POSTGRES_HOST"],
        port=os.environ.get("POSTGRES_PORT", "5432"),
        dbname=os.environ["POSTGRES_DB"],
        user=os.environ["POSTGRES_USER"],
        password=os.environ["POSTGRES_PASSWORD"],
        connect_timeout=3,
        options=(
            "-c default_transaction_read_only=on "
            "-c statement_timeout=5000 "
            "-c lock_timeout=2000"
        ),
    )
) as conn, conn.cursor() as cur:
    cur.execute(
        '''
        WITH latest AS MATERIALIZED (
            SELECT MAX(timestamp) AS latest_timestamp
            FROM public.telemetry
        )
        SELECT EXTRACT(
            EPOCH FROM clock_timestamp() - latest_timestamp
        )
        FROM latest
        '''
    )

    age = cur.fetchone()[0]

    if age is None:
        raise RuntimeError("Telemetry table is empty")

    print(float(age))
"""


def get_instance_id() -> str:
    """Retrieve the instance identity using IMDSv2."""
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    token_request = urllib.request.Request(
        f"{IMDS_URL}/latest/api/token",
        method="PUT",
        headers={
            "X-aws-ec2-metadata-token-ttl-seconds": "60",
        },
    )

    with opener.open(token_request, timeout=2) as response:
        token = response.read().decode().strip()

    instance_request = urllib.request.Request(
        f"{IMDS_URL}/latest/meta-data/instance-id",
        headers={
            "X-aws-ec2-metadata-token": token,
        },
    )

    with opener.open(instance_request, timeout=2) as response:
        instance_id = response.read().decode().strip()

    if not instance_id.startswith("i-"):
        raise RuntimeError("Invalid EC2 instance identity")

    return instance_id


class InvalidTelemetryAgeError(ValueError):
    """The collected telemetry age is not a valid measurement."""


def parse_age(raw_value: str) -> float:
    """Reject invalid or misleading freshness measurements."""
    try:
        age = float(raw_value.strip())
    except ValueError:
        raise InvalidTelemetryAgeError("Telemetry age is not numeric") from None

    if not math.isfinite(age):
        raise InvalidTelemetryAgeError("Non-finite telemetry age")

    if age < 0:
        raise InvalidTelemetryAgeError("Future telemetry timestamp detected")

    return age


def get_telemetry_age() -> float:
    """Query TimescaleDB through the existing dashboard container."""
    result = subprocess.run(
        [
            "docker",
            "compose",
            "--env-file",
            ".env.prod",
            "-f",
            "compose.prod.yml",
            "exec",
            "-T",
            "dashboard",
            "python",
            "-c",
            QUERY_SCRIPT,
        ],
        cwd=PRODUCTION_DIR,
        capture_output=True,
        text=True,
        timeout=15,
        check=True,
    )

    return parse_age(result.stdout)


def publish_metric(
    client,
    instance_id: str,
    age: float,
) -> None:
    """Publish one standard-resolution freshness measurement."""
    age = parse_age(str(age))

    client.put_metric_data(
        Namespace=NAMESPACE,
        MetricData=[
            {
                "MetricName": METRIC_NAME,
                "Dimensions": [
                    {
                        "Name": "InstanceId",
                        "Value": instance_id,
                    },
                ],
                "Value": age,
                "Unit": "Seconds",
                "StorageResolution": 60,
            },
        ],
    )


def main() -> int:
    """Collect and publish freshness, failing closed on errors."""
    try:
        import boto3
        from botocore.config import Config

        age = get_telemetry_age()
        instance_id = get_instance_id()

        session = boto3.Session(region_name=AWS_REGION)
        credentials = session.get_credentials()

        if credentials is None or credentials.method != "iam-role":
            raise RuntimeError("Expected EC2 IAM role credentials")

        client = session.client(
            "cloudwatch",
            config=Config(
                connect_timeout=3,
                read_timeout=5,
                retries={
                    "total_max_attempts": 2,
                    "mode": "standard",
                },
            ),
        )

        publish_metric(client, instance_id, age)

        print(
            json.dumps(
                {
                    "status": "published",
                    "metric": METRIC_NAME,
                    "age_seconds": round(age, 6),
                }
            )
        )

        return 0

    except InvalidTelemetryAgeError as exc:
        print(
            f"Freshness monitoring failed: {exc}",
            file=sys.stderr,
        )

        return 1

    except Exception as exc:
        # Avoid exposing database connection details or credentials.
        print(
            f"Freshness monitoring failed: {type(exc).__name__}",
            file=sys.stderr,
        )

        return 1


if __name__ == "__main__":
    sys.exit(main())
