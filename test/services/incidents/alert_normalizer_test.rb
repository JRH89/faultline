require "test_helper"

module Incidents
  class AlertNormalizerTest < ActiveSupport::TestCase
    test "normalizes PagerDuty webhook payload" do
      res = AlertNormalizer.normalize({
        event: {
          event_type: "incident.triggered",
          data: {
            id: "PD-123",
            title: "Checkout latency high",
            urgency: "high",
            service: { summary: "checkout-api" },
            html_url: "https://pagerduty.example/incidents/PD-123"
          }
        }
      })

      assert_equal "Checkout latency high", res[:title]
      assert_equal "sev1", res[:severity]
      assert_equal "pagerduty", res[:metadata]["source"]
      assert_includes res[:raw_input], "PD-123"
    end

    test "normalizes Sentry webhook payload" do
      res = AlertNormalizer.normalize({
        data: {
          issue: {
            id: "SENTRY-99",
            title: "NoMethodError in WebhookHandler",
            level: "fatal",
            culprit: "app/services/webhook_handler.rb",
            project: { slug: "checkout" }
          }
        }
      })

      assert_equal "NoMethodError in WebhookHandler", res[:title]
      assert_equal "sev1", res[:severity]
      assert_equal "sentry", res[:metadata]["source"]
      assert_includes res[:raw_input], "webhook_handler.rb"
    end

    test "normalizes Datadog webhook payload" do
      res = AlertNormalizer.normalize({
        alert_id: "dd-456",
        alert_title: "Postgres connections > 95%",
        alert_status: "Triggered",
        priority: "P2",
        body: "Pool exhausted on prod-db-1"
      })

      assert_equal "Postgres connections > 95%", res[:title]
      assert_equal "sev2", res[:severity]
      assert_equal "datadog", res[:metadata]["source"]
      assert_includes res[:raw_input], "Pool exhausted"
    end

    test "normalizes Grafana webhook payload" do
      res = AlertNormalizer.normalize({
        status: "firing",
        title: "High 5xx rate",
        alerts: [
          {
            fingerprint: "abc123",
            labels: { alertname: "High5xx", severity: "critical" },
            annotations: { summary: "503 spike on catalog", description: "Redis misses elevated" }
          }
        ]
      })

      assert_equal "High 5xx rate", res[:title]
      assert_equal "sev1", res[:severity]
      assert_equal "grafana", res[:metadata]["source"]
      assert_includes res[:raw_input], "503 spike on catalog"
    end
  end
end
