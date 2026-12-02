require "openssl"

module Api
  module V1
    class StripeWebhooksController < ActionController::API
      def create
        secret = ENV["STRIPE_WEBHOOK_SECRET"].to_s
        if secret.blank?
          return render json: { error: "Stripe webhook secret not configured" }, status: :service_unavailable
        end

        payload = request.raw_post
        sig_header = request.headers["Stripe-Signature"].to_s
        unless valid_signature?(payload, sig_header, secret)
          return render json: { error: "Invalid Stripe signature" }, status: :unauthorized
        end

        event = JSON.parse(payload)
        handle_event(event)
        render json: { received: true }
      rescue JSON::ParserError
        render json: { error: "Invalid JSON payload" }, status: :bad_request
      end

      private

      def valid_signature?(payload, sig_header, secret)
        parts = sig_header.split(",").each_with_object({}) do |pair, hash|
          k, v = pair.split("=", 2)
          hash[k.strip] = v.strip if k && v
        end
        timestamp = parts["t"]
        signature = parts["v1"]
        return false if timestamp.blank? || signature.blank?

        expected = OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{payload}")
        ActiveSupport::SecurityUtils.secure_compare(expected, signature)
      end

      def handle_event(event)
        data = event.dig("data", "object") || {}
        case event["type"]
        when "checkout.session.completed"
          workspace_id = data.dig("metadata", "workspace_id") || data["client_reference_id"]
          workspace = Workspace.find_by(id: workspace_id)
          return unless workspace

          workspace.update!(
            plan: "pro",
            stripe_customer_id: data["customer"].presence || workspace.stripe_customer_id,
            stripe_subscription_id: data["subscription"].presence || workspace.stripe_subscription_id
          )
          AuditEvent.record!(
            workspace: workspace,
            action: "billing.upgraded",
            resource: workspace,
            metadata: { plan: "pro", stripe_customer_id: workspace.stripe_customer_id }
          )
        when "customer.subscription.deleted"
          sub_id = data["id"]
          workspace = Workspace.find_by(stripe_subscription_id: sub_id)
          return unless workspace

          workspace.update!(plan: "free", stripe_subscription_id: nil)
          AuditEvent.record!(
            workspace: workspace,
            action: "billing.downgraded",
            resource: workspace,
            metadata: { plan: "free", former_subscription_id: sub_id }
          )
        end
      end
    end
  end
end
