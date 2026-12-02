class PagesController < ApplicationController
  allow_unauthenticated_access only: %i[home pricing]

  def home
    @demo_workspace = Workspace.demo_workspace
    @demo_incidents_count = @demo_workspace ? @demo_workspace.incidents.count : 3
  end

  def pricing
  end
end
