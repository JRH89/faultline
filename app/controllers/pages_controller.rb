class PagesController < ApplicationController
  allow_unauthenticated_access only: :home

  def home
    @demo_workspace = Workspace.demo_workspace
    @demo_incidents_count = @demo_workspace ? @demo_workspace.incidents.count : 3
  end
end
