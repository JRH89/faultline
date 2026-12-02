module Incidents
  class AlertNormalizer
    def self.normalize(payload)
      new(payload).normalize
    end

    def initialize(payload)
      @payload = payload.is_a?(ActionController::Parameters) ? payload.to_unsafe_h : payload.to_h
      @payload = @payload.deep_stringify_keys
    end

    def normalize
      if pagerduty_payload?
        normalize_pagerduty
      elsif sentry_payload?
        normalize_sentry
      elsif datadog_payload?
        normalize_datadog
      elsif grafana_payload?
        normalize_grafana
      else
        normalize_generic
      end
    end

    private

    def pagerduty_payload?
      @payload.dig("event", "data").is_a?(Hash) && @payload.dig("event", "event_type").to_s.start_with?("incident.")
    end

    def normalize_pagerduty
      data = @payload.dig("event", "data") || {}
      urgency = data["urgency"].to_s.downcase
      severity = urgency == "high" ? "sev1" : "sev2"
      title = data["title"].presence || "PagerDuty Incident #{data['id']}"
      raw_input = [
        "Source: PagerDuty (#{@payload.dig('event', 'event_type')})",
        "Incident ID: #{data['id']} | Urgency: #{urgency.presence || 'unknown'}",
        "Service: #{data.dig('service', 'summary')}",
        "URL: #{data['html_url']}",
        data["body"]
      ].compact.join("\n")

      {
        title: title,
        severity: severity,
        raw_input: raw_input,
        metadata: { "source" => "pagerduty", "external_id" => data["id"] }
      }
    end

    def sentry_payload?
      @payload.dig("data", "issue").is_a?(Hash) || @payload.dig("data", "event").is_a?(Hash)
    end

    def normalize_sentry
      issue = @payload.dig("data", "issue") || {}
      event = @payload.dig("data", "event") || {}
      level = (issue["level"] || event["level"]).to_s.downcase
      severity = case level
      when "fatal" then "sev1"
      when "error" then "sev2"
      when "warning" then "sev3"
      else "sev4"
      end

      title = issue["title"].presence || event["title"].presence || "Sentry Alert"
      raw_input = [
        "Source: Sentry (#{level})",
        "Project: #{issue.dig('project', 'slug') || event['project']}",
        "Culprit: #{issue['culprit'] || event['culprit']}",
        "Message: #{event['message'] || issue['metadata']&.to_json}",
        "URL: #{issue['permalink'] || event['web_url']}"
      ].compact.join("\n")

      {
        title: title,
        severity: severity,
        raw_input: raw_input,
        metadata: { "source" => "sentry", "external_id" => issue["id"] || event["event_id"] }
      }
    end

    def datadog_payload?
      @payload.key?("alert_id") || @payload.key?("alert_title") || @payload.key?("alert_status")
    end

    def normalize_datadog
      priority = @payload["priority"].to_s.downcase
      severity = case priority
      when "p1", "critical" then "sev1"
      when "p2", "high" then "sev2"
      when "p3", "normal" then "sev3"
      else "sev2"
      end

      title = @payload["alert_title"].presence || @payload["title"].presence || "Datadog Monitor Alert"
      raw_input = [
        "Source: Datadog (#{@payload['alert_status']})",
        "Monitor ID: #{@payload['alert_id']} | Scope: #{@payload['alert_scope']}",
        "Body: #{@payload['body'] || @payload['text_only_msg']}",
        "Link: #{@payload['link']}"
      ].compact.join("\n")

      {
        title: title,
        severity: severity,
        raw_input: raw_input,
        metadata: { "source" => "datadog", "external_id" => @payload["alert_id"] }
      }
    end

    def grafana_payload?
      @payload["alerts"].is_a?(Array) && @payload["status"].present?
    end

    def normalize_grafana
      first_alert = @payload["alerts"].first || {}
      labels = first_alert["labels"] || {}
      annotations = first_alert["annotations"] || {}
      sev_label = labels["severity"].to_s.downcase
      severity = %w[sev1 sev2 sev3 sev4].include?(sev_label) ? sev_label : (sev_label == "critical" ? "sev1" : "sev2")

      title = @payload["title"].presence || labels["alertname"].presence || "Grafana Alert"
      raw_input = [
        "Source: Grafana (#{@payload['status']})",
        "Summary: #{annotations['summary']}",
        "Description: #{annotations['description']}",
        "Labels: #{labels.to_json}",
        "Values: #{first_alert['valueString']}"
      ].compact.join("\n")

      {
        title: title,
        severity: severity,
        raw_input: raw_input,
        metadata: { "source" => "grafana", "external_id" => first_alert["fingerprint"] }
      }
    end

    def normalize_generic
      raw_meta = @payload["metadata"].is_a?(Hash) ? @payload["metadata"] : {}
      {
        title: @payload["title"],
        severity: @payload["severity"].presence || "sev2",
        raw_input: @payload["raw_input"],
        metadata: raw_meta.merge("source" => raw_meta["source"].presence || "webhook")
      }
    end
  end
end
