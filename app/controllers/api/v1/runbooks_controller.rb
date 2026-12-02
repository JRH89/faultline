module Api
  module V1
    class RunbooksController < ActionController::API
      rate_limit to: 120, within: 1.minute, with: -> {
        render json: { error: "Rate limit exceeded" }, status: :too_many_requests
      }
      before_action :authenticate_api_token!

      def index
        scope = @api_token.workspace.runbooks.approved.includes(:current_revision).recent
        scope = scope.with_tag(params[:tag]) if params[:tag].present?
        scope = scope.search_full_text(params[:q]) if params[:q].present?

        @api_token.touch_last_used!
        render json: {
          runbooks: scope.limit(50).map { |rb| serialize_summary(rb) }
        }
      end

      def show
        rb = @api_token.workspace.runbooks.approved.includes(:current_revision, :source_incident).find_by(slug: params[:slug])
        return render json: { error: "Approved runbook not found" }, status: :not_found unless rb

        @api_token.touch_last_used!
        rev = rb.current_revision
        render json: {
          slug: rb.slug,
          title: rb.title,
          tags: rb.tags,
          version_number: rev&.version_number,
          approved_at: rb.approved_at&.utc&.iso8601,
          summary: rev&.summary,
          markdown: rb.to_markdown,
          steps: rev&.steps || [],
          verification_checks: rev&.verification_checks || []
        }
      end

      private

      def authenticate_api_token!
        auth_header = request.headers["Authorization"].to_s
        bearer = auth_header.start_with?("Bearer ") ? auth_header.delete_prefix("Bearer ").strip : nil
        @api_token = McpApiToken.authenticate(bearer, required_scope: "mcp:read")

        unless @api_token
          render json: { error: "Unauthorized: valid Bearer token with mcp:read scope required" }, status: :unauthorized
        end
      end

      def serialize_summary(rb)
        {
          slug: rb.slug,
          title: rb.title,
          tags: rb.tags,
          version_number: rb.current_revision&.version_number,
          summary: rb.current_revision&.summary,
          approved_at: rb.approved_at&.utc&.iso8601
        }
      end
    end
  end
end
