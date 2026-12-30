Rails.application.routes.draw do
  root "alerts#index"

  resource :session
  resources :passwords, param: :token
  post "sso", to: "sso#create", as: :sso
  get "sso/callback", to: "sso#callback", as: :sso_callback
  resource :setup, only: %i[show update], controller: "setup"
  resources :invitations, only: %i[show update], param: :token

  resources :alerts, only: %i[index show update] do
    member do
      post :snooze
      delete :snooze, action: :unsnooze
    end
  end
  resources :standups, only: %i[index show], param: :date
  resources :compacts, only: %i[index show destroy], path: "activity"
  resources :agents, only: %i[index new create show destroy] do
    member do
      post :regenerate
      get :status
    end
  end

  get "pair", to: "pairings#new", as: :new_pairing
  get "pair/:code", to: "pairings#show", as: :pairing
  patch "pair/:code", to: "pairings#update"

  namespace :admin do
    resources :squads, except: %i[show new]
    resources :users, except: %i[show new], path: "people"
    resources :agents, only: %i[index destroy]
    resources :repositories, only: %i[index create update destroy] do
      member do
        post :token
        delete :token, action: :revoke_token
      end
    end
    resource :settings, only: %i[show update] do
      post :run_standup
      post :reembed
    end
  end

  namespace :api do
    namespace :v1 do
      get "me", to: "me#show"
      resources :compacts, only: :create
      post "pull_requests", to: "pull_requests#create"
      post "pairings", to: "pairings#create"
      post "pairings/claim", to: "pairings#claim"
      post "private_sessions", to: "private_sessions#create"
      delete "private_sessions", to: "private_sessions#destroy"
      get "briefing", to: "briefings#show"
      get "search", to: "searches#show"
    end
  end

  # MCP endpoint for coding agents (Streamable HTTP, stateless).
  match "mcp", to: "mcp#handle", via: %i[get post delete]

  # The client script is served by the app itself, so it always matches the server version.
  get "client/agent-standup.js", to: "client#script", as: :client_script

  get "up" => "rails/health#show", as: :rails_health_check
end
