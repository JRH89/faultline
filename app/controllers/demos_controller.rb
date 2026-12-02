class DemosController < ApplicationController
  allow_unauthenticated_access

  before_action :load_demo_workspace

  def show
    @seeded_incidents = @demo_workspace.incidents.where("(metadata->>'seeded') = 'true'").includes(:investigation_runs, :repository_source).order(:id)
    @approved_runbooks = @demo_workspace.runbooks.approved.includes(:current_revision).recent
    @sample_repo = @demo_workspace.repository_sources.find_by(source_type: "bundled_sample")
    @remaining_live_runs = remaining_live_runs
  end

  def create_incident
    sample_repo = @demo_workspace.repository_sources.find_by(source_type: "bundled_sample")
    @incident = @demo_workspace.incidents.new(
      title: params[:title].presence || "Custom Demo Incident",
      severity: params[:severity].presence || "sev2",
      raw_input: params[:raw_input],
      repository_source: sample_repo,
      metadata: { "seeded" => false, "demo_custom" => true }
    )

    if @incident.save
      run = start_demo_run(@incident)
      redirect_to demo_run_path(run), notice: "Started #{run.live? ? 'Live' : 'Recorded Replay'} investigation."
    else
      redirect_to demo_path, alert: @incident.errors.full_messages.to_sentence
    end
  end

  def investigate
    incident = @demo_workspace.incidents.find(params[:id])
    run = start_demo_run(incident)
    redirect_to demo_run_path(run), notice: "Started #{run.live? ? 'Live' : 'Recorded Replay'} investigation."
  end

  def run
    @run = InvestigationRun
      .joins(:incident)
      .where(incidents: { workspace_id: @demo_workspace.id })
      .includes(:tool_calls, :citations, incident: :repository_source)
      .find(params[:id])
    @incident = @run.incident
  end

  def mcp_preview
    preset = params[:preset].to_s
    rpc_request = case preset
    when "tools_list"
      { "jsonrpc" => "2.0", "id" => 1, "method" => "tools/list", "params" => {} }
    when "get_runbook"
      {
        "jsonrpc" => "2.0",
        "id" => 2,
        "method" => "tools/call",
        "params" => { "name" => "get_runbook", "arguments" => { "slug" => "redis-cache-stampede-mitigation" } }
      }
    else
      {
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => { "name" => "list_runbooks", "arguments" => {} }
      }
    end

    actor = DemoMcpActor.new("demo")
    server = Mcp::KnowledgeServer.new(workspace: @demo_workspace, token: actor)
    @mcp_preview_request = rpc_request
    @mcp_preview_response = server.handle(rpc_request)
    @seeded_incidents = @demo_workspace.incidents.where("(metadata->>'seeded') = 'true'").includes(:investigation_runs, :repository_source).order(:id)
    @approved_runbooks = @demo_workspace.runbooks.approved.includes(:current_revision).recent
    @sample_repo = @demo_workspace.repository_sources.find_by(source_type: "bundled_sample")
    @remaining_live_runs = remaining_live_runs
    render :show
  end

  DemoMcpActor = Struct.new(:id) do
    def touch_last_used!
      nil
    end
  end

  private

  def load_demo_workspace
    @demo_workspace = Workspace.demo_workspace
    unless @demo_workspace
      Demo::Seeder.seed!
      @demo_workspace = Workspace.demo_workspace
    end
  end

  def start_demo_run(incident)
    mode = choose_demo_mode
    run = incident.investigation_runs.create!(
      status: "queued",
      mode: mode,
      max_steps: 10
    )

    if mode == "replay"
      # Execute replay synchronously so visitors see immediate populated results even without a background worker running
      Investigations::RunJob.perform_now(run.id)
    else
      Investigations::RunJob.perform_later(run.id)
    end
    run
  end

  def choose_demo_mode
    return "replay" unless Ai::Client.live_configured?
    return "replay" if remaining_live_runs <= 0

    increment_live_run_counter!
    "live"
  end

  def live_limit_per_hour
    ENV.fetch("FAULTLINE_DEMO_LIVE_LIMIT_PER_HOUR", 3).to_i
  end

  def rate_limit_key
    "faultline:demo:live:#{request.remote_ip}:#{Time.current.utc.strftime('%Y%m%d%H')}"
  end

  def remaining_live_runs
    return 0 unless Ai::Client.live_configured?

    used = Rails.cache.read(rate_limit_key).to_i
    [ live_limit_per_hour - used, 0 ].max
  end

  def increment_live_run_counter!
    used = Rails.cache.read(rate_limit_key).to_i
    Rails.cache.write(rate_limit_key, used + 1, expires_in: 1.hour)
  end
end
