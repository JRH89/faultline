require "json"
require "net/http"
require "securerandom"

module Auth
  class GithubController < ApplicationController
    allow_unauthenticated_access

    def self.configured?
      ENV["GITHUB_CLIENT_ID"].present? && ENV["GITHUB_CLIENT_SECRET"].present?
    end

    def new
      unless self.class.configured?
        return redirect_to new_session_path, alert: "GitHub OAuth is not configured on this server."
      end

      state = SecureRandom.hex(24)
      session[:github_oauth_state] = state

      params_str = URI.encode_www_form(
        client_id: ENV.fetch("GITHUB_CLIENT_ID"),
        redirect_uri: auth_github_callback_url,
        scope: "read:user user:email",
        state: state
      )
      redirect_to "https://github.com/login/oauth/authorize?#{params_str}", allow_other_host: true
    end

    def callback
      unless self.class.configured?
        return redirect_to new_session_path, alert: "GitHub OAuth is not configured."
      end

      expected_state = session.delete(:github_oauth_state)
      if expected_state.blank? || !ActiveSupport::SecurityUtils.secure_compare(expected_state, params[:state].to_s)
        return redirect_to new_session_path, alert: "Invalid OAuth state. Please try again."
      end

      access_token = exchange_code_for_token(params[:code].to_s)
      return redirect_to new_session_path, alert: "GitHub authentication failed." if access_token.blank?

      profile = fetch_github_profile(access_token)
      email = profile[:email].to_s.strip.downcase
      return redirect_to new_session_path, alert: "Could not read a verified email address from GitHub." if email.blank?

      user = find_or_create_user!(email: email, name: profile[:name].presence || profile[:login].presence || email.split("@").first)
      start_new_session_for(user)
      redirect_to after_authentication_url, notice: "Signed in with GitHub as #{user.name}."
    rescue StandardError => e
      Rails.logger.warn("[Auth::GithubController] OAuth error: #{e.message}")
      redirect_to new_session_path, alert: "GitHub sign-in failed. Please try again."
    end

    private

    def exchange_code_for_token(code)
      uri = URI("https://github.com/login/oauth/access_token")
      req = Net::HTTP::Post.new(uri)
      req["Accept"] = "application/json"
      req.set_form_data(
        client_id: ENV.fetch("GITHUB_CLIENT_ID"),
        client_secret: ENV.fetch("GITHUB_CLIENT_SECRET"),
        code: code,
        redirect_uri: auth_github_callback_url
      )
      res = perform_http(uri, req)
      JSON.parse(res.body)["access_token"]
    end

    def fetch_github_profile(token)
      user_json = github_get("https://api.github.com/user", token)
      email = user_json["email"]

      if email.blank?
        emails = Array(github_get("https://api.github.com/user/emails", token))
        primary = emails.find { |e| e["primary"] && e["verified"] } || emails.find { |e| e["verified"] }
        email = primary&.dig("email")
      end

      { email: email, name: user_json["name"], login: user_json["login"] }
    end

    def github_get(url, token)
      uri = URI(url)
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{token}"
      req["Accept"] = "application/vnd.github+json"
      req["User-Agent"] = "Faultline"
      JSON.parse(perform_http(uri, req).body)
    end

    def perform_http(uri, req)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 8
      http.read_timeout = 8
      http.request(req)
    end

    def find_or_create_user!(email:, name:)
      existing = User.find_by(email_address: email)
      return existing if existing

      random_pw = SecureRandom.hex(20)
      user = nil
      ActiveRecord::Base.transaction do
        user = User.create!(name: name, email_address: email, password: random_pw, password_confirmation: random_pw)
        workspace = Workspace.create!(name: "#{name}'s Workspace", owner: user)
        WorkspaceMembership.create!(workspace: workspace, user: user, role: "owner")
        AuditEvent.record!(workspace: workspace, actor: user, action: "workspace.created", resource: workspace, metadata: { via: "github_oauth" })
      end
      user
    end
  end
end
