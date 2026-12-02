Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "sitemap.xml", to: "sitemaps#show", defaults: { format: :xml }

  root "pages#home"

  # Authentication
  resource :session, only: %i[new create destroy]
  resource :registration, only: %i[new create]
  resources :passwords, param: :token, only: %i[new create edit update]
  resource :workspace_switch, only: %i[create]
  resources :workspace_invitations, only: %i[create destroy]
  get "invitations/:token", to: "workspace_invitations#show", as: :accept_invitation_page
  post "invitations/:token/accept", to: "workspace_invitations#accept", as: :accept_workspace_invitation

  # Zero-friction Interactive Demo
  get "demo", to: "demos#show", as: :demo
  post "demo/incidents", to: "demos#create_incident", as: :demo_incidents
  post "demo/incidents/:id/investigate", to: "demos#investigate", as: :demo_investigate
  get "demo/runs/:id", to: "demos#run", as: :demo_run

  # Authenticated Product App
  get "dashboard", to: "dashboard#show", as: :dashboard
  get "analytics", to: "analytics#show", as: :analytics

  resources :incidents, only: %i[index show new create] do
    member do
      post :investigate
      post :cancel_run
      get :review
      post :approve
    end
  end

  resources :runbooks, param: :slug, only: %i[index show edit update] do
    member do
      get :export
    end
  end

  get "settings", to: "settings#show", as: :settings
  resources :repository_sources, only: %i[create destroy] do
    member do
      post :sync
    end
  end
  resources :mcp_server_configs, only: %i[create update destroy]
  resources :mcp_api_tokens, only: %i[create destroy]

  # Two-way MCP Server (Streamable HTTP JSON-RPC 2.0)
  post "mcp", to: "mcp#create"

  # External Webhook Incident Intake API
  namespace :api do
    namespace :v1 do
      resources :incidents, only: %i[create]
    end
  end
end
