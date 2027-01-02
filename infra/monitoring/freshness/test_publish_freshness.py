import subprocess
import unittest
from unittest.mock import Mock, patch

import publish_freshness as monitor


class TestParseAge(unittest.TestCase):
    def test_valid_age(self):
        self.assertEqual(monitor.parse_age("0.125\n"), 0.125)

    def test_zero_age(self):
        self.assertEqual(monitor.parse_age("0"), 0.0)

    def test_stale_age(self):
        self.assertEqual(monitor.parse_age("600"), 600.0)

    def test_invalid_ages(self):
        for value in (
            "",
            "None",
            "invalid",
            "-1",
            "nan",
            "inf",
            "-inf",
        ):
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    monitor.parse_age(value)

    def test_small_negative_age_rejected(self):
        with self.assertRaisesRegex(
            monitor.InvalidTelemetryAgeError,
            "Future telemetry timestamp detected",
        ):
            monitor.parse_age("-0.013569")

    def test_non_numeric_age_safe_error(self):
        with self.assertRaisesRegex(
            monitor.InvalidTelemetryAgeError,
            "^Telemetry age is not numeric$",
        ):
            monitor.parse_age("unexpected output")

    def test_non_finite_age_safe_error(self):
        with self.assertRaisesRegex(
            monitor.InvalidTelemetryAgeError,
            "^Non-finite telemetry age$",
        ):
            monitor.parse_age("nan")


class TestTelemetryQuery(unittest.TestCase):
    @patch("publish_freshness.subprocess.run")
    def test_successful_query(self, run):
        run.return_value.stdout = "0.25\n"

        self.assertEqual(monitor.get_telemetry_age(), 0.25)

        kwargs = run.call_args.kwargs

        self.assertEqual(kwargs["timeout"], 15)
        self.assertTrue(kwargs["check"])
        self.assertTrue(kwargs["capture_output"])

    @patch("publish_freshness.subprocess.run")
    def test_database_failure(self, run):
        run.side_effect = subprocess.CalledProcessError(
            1,
            ["docker"],
        )

        with self.assertRaises(subprocess.CalledProcessError):
            monitor.get_telemetry_age()

    @patch("publish_freshness.subprocess.run")
    def test_query_timeout(self, run):
        run.side_effect = subprocess.TimeoutExpired(
            ["docker"],
            15,
        )

        with self.assertRaises(subprocess.TimeoutExpired):
            monitor.get_telemetry_age()

    @patch("publish_freshness.subprocess.run")
    def test_invalid_query_output(self, run):
        run.return_value.stdout = "invalid"

        with self.assertRaises(ValueError):
            monitor.get_telemetry_age()

    def test_query_uses_current_wall_clock(self):
        self.assertIn(
            "clock_timestamp()",
            monitor.QUERY_SCRIPT,
        )

        self.assertIn(
            "AS MATERIALIZED",
            monitor.QUERY_SCRIPT,
        )

        self.assertNotIn(
            "statement_timestamp()",
            monitor.QUERY_SCRIPT,
        )


class TestMetricPublishing(unittest.TestCase):
    def test_metric_payload(self):
        client = Mock()

        monitor.publish_metric(
            client,
            "i-test",
            0.25,
        )

        client.put_metric_data.assert_called_once_with(
            Namespace="TelemetryPipeline/Production",
            MetricData=[
                {
                    "MetricName": "TelemetryAgeSeconds",
                    "Dimensions": [
                        {
                            "Name": "InstanceId",
                            "Value": "i-test",
                        },
                    ],
                    "Value": 0.25,
                    "Unit": "Seconds",
                    "StorageResolution": 60,
                },
            ],
        )

    def test_invalid_metric_not_published(self):
        client = Mock()

        with self.assertRaises(ValueError):
            monitor.publish_metric(
                client,
                "i-test",
                -1,
            )

        client.put_metric_data.assert_not_called()

    def test_aws_failure_propagates(self):
        client = Mock()
        client.put_metric_data.side_effect = RuntimeError("AWS unavailable")

        with self.assertRaises(RuntimeError):
            monitor.publish_metric(
                client,
                "i-test",
                0.25,
            )


if __name__ == "__main__":
    unittest.main()
