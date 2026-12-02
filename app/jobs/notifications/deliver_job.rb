require "json"
require "net/http"
require "openssl"

module Notifications
  class DeliverJob < ApplicationJob
    queue_as :default

    TIMEOUT_SECONDS = 8

    def perform(webhook_id, event_name, payload)
      webhook = NotificationWebhook.find_by(id: webhook_id)
      return unless webhook&.enabled?

      uri = Mcp::SsrfGuard.validate_url!(webhook.endpoint_url)
      body = format_payload(webhook.webhook_type, event_name, payload)
      json_body = JSON.generate(body)

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = TIMEOUT_SECONDS
      http.read_timeout = TIMEOUT_SECONDS

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Content-Type"] = "application/json"
      request["User-Agent"] = "Faultline-Webhook/1.0"
      request["X-Faultline-Event"] = event_name

      if webhook.signing_secret.present?
        sig = OpenSSL::HMAC.hexdigest("SHA256", webhook.signing_secret, json_body)
        request["X-Faultline-Signature-256"] = "sha256=#{sig}"
      end

      request.body = json_body
      response = http.request(request)

      if response.is_a?(Net::HTTPSuccess)
        webhook.update_columns(last_delivered_at: Time.current, last_error: nil)
      else
        webhook.update_columns(last_error: "HTTP #{response.code}: #{response.body.to_s.truncate(200)}")
      end
    rescue StandardError => e
      webhook&.update_columns(last_error: e.message.to_s.truncate(300))
    end

    private

    def format_payload(webhook_type, event_name, payload)
      summary_line = build_summary_line(event_name, payload)

      case webhook_type
      when "slack"
        {
          text: summary_line,
          blocks: [
            {
              type: "section",
              text: { type: "mrkdwn", text: "*Faultline* · `#{event_name}`\n#{summary_line}" }
            }
          ]
        }
      when "discord"
        {
          content: "**Faultline** (`#{event_name}`)\n#{summary_line}"
        }
      else
        {
          event: event_name,
          timestamp: Time.current.utc.iso8601,
          data: payload
        }
      end
    end

    def build_summary_line(event_name, payload)
      data = payload.stringify_keys
      case event_name
      when "investigation.completed"
        "Investigation completed for *#{data['title']}* (#{data['verified']}/#{data['total']} citations verified)."
      when "runbook.approved"
        "Runbook approved & live on `/mcp`: *#{data['title']}* (`#{data['slug']}` v#{data['version_number']})."
      when "incident.created"
        "New #{data['severity'].to_s.upcase} incident created: *#{data['title']}*."
      else
        data["message"].presence || "Faultline test notification delivered successfully."
      end
    end
  end
end
