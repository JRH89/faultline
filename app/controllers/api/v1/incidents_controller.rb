module Api
  module V1
    class IncidentsController < ActionController::API
      rate_limit to: 60, within: 1.minute, only: :create, with: -> {
        render json: { error: "Rate limit exceeded" }, status: :too_many_requests
      }
      before_action :authenticate_read_token!, only: %i[index show]
      before_action :authenticate_write_token!, only: %i[create]

      def index
        scope = @api_token.workspace.incidents.includes(:investigation_runs).recent
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(severity: params[:severity]) if params[:severity].present?

        @api_token.touch_last_used!
        render json: {
          incidents: scope.limit(50).map { |inc| serialize_incident(inc) }
        }
      end

      def show
        inc = @api_token.workspace.incidents.includes(:investigation_runs).find_by(id: params[:id])
        return render json: { error: "Incident not found" }, status: :not_found unless inc

        @api_token.touch_last_used!
        render json: serialize_incident(inc, include_raw: true)
      end

      def create
        workspace = @api_token.workspace
        repo_source = if params[:repository_source_id].present?
          workspace.repository_sources.find_by(id: params[:repository_source_id])
        else
          workspace.repository_sources.first
        end

        normalized = Incidents::AlertNormalizer.normalize(params)
        incident = workspace.incidents.new(
          title: normalized[:title],
          severity: normalized[:severity],
          raw_input: normalized[:raw_input],
          repository_source: repo_source,
          metadata: normalized[:metadata]
        )

        unless incident.save
          return render json: { error: "Validation failed", details: incident.errors.full_messages }, status: :unprocessable_entity
        end

        @api_token.touch_last_used!
        AuditEvent.record!(
          workspace: workspace,
          actor: @api_token,
          action: "incident.created_via_webhook",
          resource: incident,
          metadata: { severity: incident.severity }
        )

        run = nil
        if ActiveModel::Type::Boolean.new.cast(params[:auto_investigate])
          mode = Ai::Client.live_configured? ? "live" : "replay"
          run = incident.investigation_runs.create!(status: "queued", mode: mode)
          Investigations::RunJob.perform_later(run.id)
        end

        render json: {
          id: incident.id,
          title: incident.title,
          severity: incident.severity,
          status: incident.status,
          investigation_run_id: run&.id
        }, status: :created
      end

      private

      def authenticate_write_token!
        auth_header = request.headers["Authorization"].to_s
        bearer = auth_header.start_with?("Bearer ") ? auth_header.delete_prefix("Bearer ").strip : nil
        @api_token = McpApiToken.authenticate(bearer, required_scope: "incidents:write")

        unless @api_token
          render json: { error: "Unauthorized: valid Bearer token with incidents:write scope required" }, status: :unauthorized
        end
      end

      def authenticate_read_token!
        auth_header = request.headers["Authorization"].to_s
        bearer = auth_header.start_with?("Bearer ") ? auth_header.delete_prefix("Bearer ").strip : nil
        @api_token = McpApiToken.authenticate(bearer, required_scope: "mcp:read")

        unless @api_token
          render json: { error: "Unauthorized: valid Bearer token with mcp:read scope required" }, status: :unauthorized
        end
      end

      def serialize_incident(inc, include_raw: false)
        latest = inc.latest_run
        data = {
          id: inc.id,
          title: inc.title,
          severity: inc.severity,
          status: inc.status,
          created_at: inc.created_at.utc.iso8601,
          latest_run: latest ? {
            id: latest.id,
            status: latest.status,
            mode: latest.mode,
            provider: latest.provider,
            model: latest.model,
            verification_summary: latest.verification_summary
          } : nil
        }
        data[:raw_input] = inc.raw_input if include_raw
        data
      end
    end
  end
end
