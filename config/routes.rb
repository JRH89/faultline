Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "sitemap.xml", to: "sitemaps#show", defaults: { format: :xml }

  root "pages#home"
  get "docs", to: "docs#show", as: :docs
  get "pricing", to: "pages#pricing", as: :pricing
  get "shared/runbooks/:token", to: "shared_runbooks#show", as: :shared_runbook

  # Authentication & Workspaces
  resource :session, only: %i[new create destroy]
  resource :registration, only: %i[new create]
  resources :passwords, param: :token, only: %i[new create edit update]
  get "auth/github", to: "auth/github#new", as: :auth_github
  get "auth/github/callback", to: "auth/github#callback", as: :auth_github_callback
  resource :account, only: %i[show update] do
    patch :update_password
    delete "sessions/:id", to: "accounts#revoke_session", as: :revoke_session
  end
  resource :workspace_switch, only: %i[create]
  resources :workspaces, only: %i[create update]
  resources :workspace_memberships, only: %i[destroy]
  resources :workspace_invitations, only: %i[create destroy]
  get "invitations/:token", to: "workspace_invitations#show", as: :accept_invitation_page
  post "invitations/:token/accept", to: "workspace_invitations#accept", as: :accept_workspace_invitation

  # Zero-friction Interactive Demo
  get "demo", to: "demos#show", as: :demo
  post "demo/incidents", to: "demos#create_incident", as: :demo_incidents
  post "demo/incidents/:id/investigate", to: "demos#investigate", as: :demo_investigate
  post "demo/mcp_preview", to: "demos#mcp_preview", as: :demo_mcp_preview
  get "demo/runs/:id", to: "demos#run", as: :demo_run

  # Authenticated Product App
  get "dashboard", to: "dashboard#show", as: :dashboard
  get "analytics", to: "analytics#show", as: :analytics
  get "search", to: "search#index", as: :search
  get "playground", to: "mcp_playgrounds#show", as: :mcp_playground
  post "playground/execute", to: "mcp_playgrounds#execute", as: :execute_mcp_playground

  resources :incidents, only: %i[index show new create destroy] do
    collection do
      get :export
    end
    resources :incident_comments, only: %i[create destroy]
    member do
      get :export_postmortem
      post :investigate
      post :cancel_run
      get :review
      post :approve
      post :resolve
      post :reopen
    end
  end

  resources :runbooks, param: :slug, only: %i[index show new create edit update] do
    collection do
      get :export_all
    end
    member do
      get :export
      post :archive
      post :restore
      post :verify
      post :toggle_share
    end
  end

  get "settings", to: "settings#show", as: :settings
  get "settings/audit_export", to: "settings#audit_export", as: :audit_export
  resources :repository_sources, only: %i[create destroy] do
    member do
      post :sync
    end
  end
  resources :mcp_server_configs, only: %i[create update destroy]
  resources :mcp_api_tokens, only: %i[create destroy]
  resources :notification_webhooks, only: %i[create update destroy] do
    member do
      post :test_delivery
    end
  end

  # Two-way MCP Server (Streamable HTTP JSON-RPC 2.0)
  post "mcp", to: "mcp#create"

  # External Webhook APIs
  namespace :api do
    namespace :v1 do
      get :health, to: "health#show"
      resources :incidents, only: %i[index show create]
      resources :runbooks, param: :slug, only: %i[index show]
      post "github_webhooks/:repository_source_id", to: "github_webhooks#create", as: :github_webhook
      post "stripe_webhooks", to: "stripe_webhooks#create", as: :stripe_webhook
    end
  end
end
