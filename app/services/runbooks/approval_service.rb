module Runbooks
  class ApprovalService
    def initialize(workspace:, actor:, incident: nil, investigation_run: nil, runbook: nil)
      @workspace = workspace
      @actor = actor
      @incident = incident
      @investigation_run = investigation_run
      @runbook = runbook
    end

    def call(attributes)
      ActiveRecord::Base.transaction do
        now = Time.current

        runbook = @runbook || find_or_build_runbook(attributes)
        runbook.title = attributes[:title].presence || runbook.title
        runbook.tags = attributes[:tags] if attributes.key?(:tags)
        runbook.status = "approved"
        runbook.approved_by = @actor
        runbook.approved_at = now
        runbook.save!

        next_version = (runbook.revisions.maximum(:version_number) || 0) + 1
        revision = runbook.revisions.create!(
          investigation_run: @investigation_run,
          version_number: next_version,
          summary: attributes[:summary].to_s,
          timeline: normalize_list(attributes[:timeline]),
          root_cause_hypotheses: normalize_list(attributes[:root_cause_hypotheses]),
          steps: normalize_list(attributes[:steps]),
          verification_checks: normalize_list(attributes[:verification_checks]),
          created_by: @actor,
          approved_by: @actor,
          approved_at: now
        )

        runbook.update!(current_revision: revision)
        runbook.refresh_search_vector!

        if @incident.present?
          @incident.update!(status: "resolved")
        end

        AuditEvent.record!(
          workspace: @workspace,
          actor: @actor,
          action: "runbook.approved",
          resource: runbook,
          metadata: {
            runbook_slug: runbook.slug,
            version_number: revision.version_number,
            incident_id: @incident&.id
          }
        )

        Notifications::Dispatcher.dispatch(
          workspace: @workspace,
          event: "runbook.approved",
          payload: {
            "title" => runbook.title,
            "slug" => runbook.slug,
            "version_number" => revision.version_number
          }
        )

        runbook
      end
    end

    private

    def find_or_build_runbook(attributes)
      existing = @incident ? @workspace.runbooks.find_by(source_incident_id: @incident.id) : nil
      return existing if existing

      @workspace.runbooks.new(
        source_incident: @incident,
        title: attributes[:title].presence || @incident&.title || "Untitled Runbook",
        status: "draft"
      )
    end

    def normalize_list(value)
      case value
      when String
        parsed = JSON.parse(value)
        parsed.is_a?(Array) ? parsed : []
      when Array
        value
      else
        []
      end
    rescue JSON::ParserError
      []
    end
  end
end
