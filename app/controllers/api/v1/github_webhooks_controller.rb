require "openssl"

module Api
  module V1
    class GithubWebhooksController < ActionController::API
      rate_limit to: 60, within: 1.minute, only: :create, with: -> {
        render json: { error: "Rate limit exceeded" }, status: :too_many_requests
      }

      def create
        source = RepositorySource.find_by(id: params[:repository_source_id])
        return render json: { error: "Repository source not found" }, status: :not_found unless source

        unless valid_signature?(source)
          return render json: { error: "Invalid webhook signature" }, status: :unauthorized
        end

        event = request.headers["X-GitHub-Event"].to_s
        return render json: { status: "pong" }, status: :ok if event == "ping"

        if event == "push"
          payload = begin
            JSON.parse(request.raw_post)
          rescue JSON::ParserError
            {}
          end
          pushed_ref = payload["ref"].to_s
          expected_ref = "refs/heads/#{source.default_branch}"

          if pushed_ref.blank? || pushed_ref == expected_ref
            Repositories::SyncJob.perform_later(source.id)
            AuditEvent.record!(
              workspace: source.workspace,
              actor_type: "GitHubWebhook",
              actor_id: source.id.to_s,
              action: "repository_source.webhook_sync_queued",
              resource: source,
              metadata: { ref: pushed_ref.presence || expected_ref }
            )
            return render json: { status: "sync_queued", repository_source_id: source.id }, status: :accepted
          end
        end

        render json: { status: "ignored", event: event }, status: :ok
      end

      private

      def valid_signature?(source)
        return false if source.webhook_secret.blank?

        provided = request.headers["X-Hub-Signature-256"].to_s
        return false unless provided.start_with?("sha256=")

        expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', source.webhook_secret, request.raw_post)}"
        ActiveSupport::SecurityUtils.secure_compare(expected, provided)
      end
    end
  end
end
