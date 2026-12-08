Rails.application.routes.draw do
  # Built-in Rails health check (GET /up)
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    resource :session, only: %i[create]
    resource :account, only: %i[update destroy] do
      resource :profile_picture, only: %i[show create update destroy]
    end

    resources :listings, only: %i[index create update destroy] do
      collection do
        get :fee_preview
      end
      member do
        post :buy
      end
    end

    resource :stash, only: %i[show], controller: :stash
    resource :drops, only: %i[show] do
      post :claim
    end
    resources :items, only: %i[index]
    resources :bots, only: %i[index] do
      collection do
        post :restock
      end
    end
    resources :transactions, only: %i[index]
  end
end
