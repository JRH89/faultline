class McpPlaygroundsController < ApplicationController
  def show
    @method_name = params[:rpc_method].presence || "tools/list"
    @tool_name = params[:tool_name].presence || "list_runbooks"
    @arguments_json = params[:arguments_json].presence || "{}"
    @approved_runbooks = current_workspace.runbooks.approved.order(:slug).limit(10)
  end

  def execute
    @method_name = params[:rpc_method].presence || "tools/call"
    @tool_name = params[:tool_name].presence || "list_runbooks"
    @arguments_json = params[:arguments_json].presence || "{}"
    @approved_runbooks = current_workspace.runbooks.approved.order(:slug).limit(10)

    parsed_args = begin
      JSON.parse(@arguments_json)
    rescue JSON::ParserError => e
      flash.now[:alert] = "Invalid JSON arguments: #{e.message}"
      return render :show, status: :unprocessable_entity
    end

    @rpc_request = if @method_name == "tools/call"
      {
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => { "name" => @tool_name, "arguments" => parsed_args }
      }
    else
      { "jsonrpc" => "2.0", "id" => 1, "method" => @method_name, "params" => {} }
    end

    # Execute through the exact same Mcp::KnowledgeServer used by POST /mcp
    playground_actor = PlaygroundActor.new(current_user.id)

    server = Mcp::KnowledgeServer.new(workspace: current_workspace, token: playground_actor)
    @rpc_response = server.handle(@rpc_request)
    render :show
  end

  PlaygroundActor = Struct.new(:id) do
    def touch_last_used!
      nil
    end
  end
end
