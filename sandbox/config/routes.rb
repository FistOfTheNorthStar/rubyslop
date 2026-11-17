Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      resources :expenses do
        member do
          post :approve
          post :reject
        end
      end
      get "team/expenses_export", to: "team_exports#show", defaults: { format: "csv" }
    end
  end
end
