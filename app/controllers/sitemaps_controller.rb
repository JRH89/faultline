class SitemapsController < ApplicationController
  allow_unauthenticated_access

  def show
    @pages = [
      { loc: root_url, changefreq: "weekly", priority: "1.0" },
      { loc: demo_url, changefreq: "weekly", priority: "0.9" },
      { loc: docs_url, changefreq: "weekly", priority: "0.8" },
      { loc: new_registration_url, changefreq: "monthly", priority: "0.6" },
      { loc: new_session_url, changefreq: "monthly", priority: "0.5" }
    ]
    respond_to do |format|
      format.xml
    end
  end
end
