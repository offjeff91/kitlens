Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  # "Testar": upload a photo, see the club by nearest neighbours and the sheet (OCR + sponsor table, optional local VLM)
  root "testar#index"
  post "testar", to: "testar#create"
  get "uploads/:id", to: "testar#imagem", as: :upload, format: false, constraints: { id: /[0-9a-f]{16}\.[a-z]+/ }
  get "ficha/:id", to: "ficha#show", as: :ficha, format: false, constraints: { id: /[0-9a-f]{16}\.[a-z]+/ }
  get "cache/:id", to: "ficha#miniatura", as: :miniatura_cache, format: false, constraints: { id: /[0-9a-f]{16}/ }

  # Save a tested photo as a labelled reference (it votes from the next search on; no retraining)
  post "referencias", to: "referencias#create"
  get "fotos/:pasta/*arquivo", to: "exemplos#foto", as: :foto, format: false
  get "clubes/buscar", to: "clubes#buscar", as: :clubes_buscar

  namespace :api do
    namespace :v1 do
      post "identificar", to: "identificacoes#create"
    end
  end

  # "Como funciona"
  get "aprender", to: "aprender#index"
end
