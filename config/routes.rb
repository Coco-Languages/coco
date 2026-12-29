Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # La app (Hotwire)
  root "searches#new"
  get "/entrar" => "sessions#new", as: :login
  post "/entrar" => "sessions#create"
  delete "/salir" => "sessions#destroy", as: :logout
  get "/privacidad" => "pages#privacy", as: :privacy
  get "/hola" => "onboarding#welcome", as: :welcome # la portada (Bienvenida v4 de Paco)
  get "/bienvenida" => "onboarding#show", as: :onboarding
  post "/bienvenida" => "onboarding#create"
  get "/bienvenida/primera-carta" => "onboarding#first_card", as: :onboarding_first_card
  post "/bienvenida/primera-carta" => "onboarding#create_first_card"
  get "/registro" => "registrations#new", as: :signup
  post "/registro" => "registrations#create"
  post "/buscar" => "searches#create", as: :search
  post "/buscar/vivo" => "search_streams#create", as: :search_stream # en dos tiempos (search_controller.js)
  post "/buscar/tiempo" => "searches#timing", as: :search_timing # lo que tardó en verse (AiResponse#record_client_timing)
  get "/lista" => "terms#index", as: :terms
  resources :terms, path: "terminos", only: :show do
    member do
      patch :add_to_list, path: "lista"
      patch :discard, path: "descartar"
      patch :other_sense, path: "otro-sentido"
      patch :note, path: "nota"
      get :share, path: "compartir" # el ícono de la definición (y el del popover): la vista previa, sin escribir
      post :create_share, path: "compartir" # «Compartir» en la vista previa: crea el link
    end
    resource :card, path: "carta", only: %i[new create], path_names: { new: "" }
  end
  resources :cards, path: "cartas", only: %i[edit update destroy], path_names: { edit: "editar" } do
    get :source, path: "fuente", on: :member
  end
  # Compartir una definición (SharedDefinition): /d/:token es pública, el link sirve de invitación
  get "/d/:token" => "shared_definitions#show", as: :shared_definition
  post "/d/:token/invitacion" => "shared_definitions#invite", as: :shared_definition_invitation # solo admins, quien la compartió
  post "/d/:token/guardar" => "shared_definitions#save", as: :shared_definition_save # quien la recibe, a sus cartas
  post "/d/:token/opinion" => "shared_definitions#feedback", as: :shared_definition_feedback # ¿te quedó claro? (sin cuenta)
  patch "/d/:token/opinion/:id" => "shared_definitions#feedback_note", as: :shared_definition_feedback_note # qué no quedó claro
  get "/compartir" => "shared_definitions#new", as: :new_share # "Compartir una definición con un amigo" (menú del inicio)
  post "/compartir" => "shared_definitions#search", as: :share_search # la búsqueda con otro par de idiomas
  get "/estudiar" => "study#show", as: :study
  resources :contents, path: "consumir", only: %i[new create show], path_names: { new: "" } # Consumir (ContentsController, Content)
  patch "/estudiar/:id" => "study#grade", as: :grade
  patch "/nivel" => "levels#update", as: :level
  post "/reportes" => "reports#create", as: :reports # "Algo raro" (Report)
  get "/admin/busquedas" => "admin/searches#index", as: :admin_searches
  get "/admin/busquedas/:id" => "admin/searches#show", as: :admin_search
  patch "/admin/reportes/:id/revisado" => "admin/reports#resolve", as: :resolve_admin_report
  post "/admin/sql" => "admin/sql#create" # solo lectura, para Claude (ReadonlySql, bin/prod-sql)

  # API de la extensión: mismas rutas que la app vieja (cocomio-languages/config/routes.rb).
  post "/login" => "api/sessions#create"
  delete "/users/logout" => "api/sessions#destroy"

  namespace :api do
    namespace :v1 do
      get "/my_languages" => "ai_dictionary#languages"
      put "/my_languages/:id" => "ai_dictionary#update_language"
      post "/reports" => "reports#create" # "Algo raro" desde el popover
      post "/client_errors" => "client_errors#create" # errores de JS de la extensión → Sentry
      post "/ai_dictionary/search" => "ai_dictionary#search"
      post "/ai_dictionary/search_stream" => "search_streams#create" # en dos tiempos (NDJSON)
      post "/ai_dictionary/timing" => "ai_dictionary#timing" # lo que tardó en verse
      get "/captured_terms" => "ai_dictionary#list"
      get "/captured_terms/:id" => "ai_dictionary#show"
      put "/captured_terms/:id/add_to_list" => "ai_dictionary#add_to_list"
      put "/captured_terms/:id/discard" => "ai_dictionary#discard"
      post "/captured_terms/:id/other_sense" => "ai_dictionary#other_sense"
      put "/captured_terms/:id/note" => "ai_dictionary#note"
      get "/captured_terms/:id/flashcard_candidates" => "flashcards#candidates"
      get "/flashcards/due" => "flashcards#due" # antes de /:id para que "due" no se lea como id
      get "/flashcards" => "flashcards#index"
      post "/flashcards" => "flashcards#create"
      get "/flashcards/:id/source" => "flashcards#source"
      put "/flashcards/:id/study" => "flashcards#study"
      put "/flashcards/:id" => "flashcards#update"
      delete "/flashcards/:id" => "flashcards#destroy"
    end
  end
end
