class SearchController < ApplicationController
  def index
    q = params[:q].to_s.strip
    if q.blank?
      incidents = current_workspace.incidents.recent.limit(5)
      runbooks = current_workspace.runbooks.recent.limit(5)
    else
      like = "%#{ActiveRecord::Base.sanitize_sql_like(q)}%"
      incidents = current_workspace.incidents.where(
        "search_vector @@ plainto_tsquery('english', ?) OR title ILIKE ?", q, like
      ).recent.limit(6)
      runbooks = current_workspace.runbooks.where(
        "search_vector @@ plainto_tsquery('english', ?) OR title ILIKE ? OR slug ILIKE ?", q, like, like
      ).recent.limit(6)
    end

    render json: {
      incidents: incidents.map { |i| { id: i.id, title: i.title, severity: i.severity, status: i.status, url: incident_path(i) } },
      runbooks: runbooks.map { |r| { slug: r.slug, title: r.title, status: r.status, url: runbook_path(r) } }
    }
  end
end
