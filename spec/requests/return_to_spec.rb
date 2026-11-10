require "rails_helper"

# El Atajo de iOS abre /?word=...: si no hay sesión, tras entrar se vuelve ahí con los parámetros.
RSpec.describe "Volver a la página pedida tras entrar", type: :request do
  let!(:user) { create(:user, email: "paco@example.com", password: "secreto123") }

  before do
    create(:user_language, :student, user: user)
    user.user_languages.create!(native: true, language: create(:language, :inglés))
  end

  it "al entrar, vuelve a la URL del Atajo con sus parámetros" do
    get "/?focus=context&word=milagro"
    expect(response).to redirect_to("/entrar")

    post "/entrar", params: { email: "paco@example.com", password: "secreto123" }
    expect(response).to redirect_to("/?focus=context&word=milagro")
  end

  it "sin página pendiente, va a la búsqueda" do
    post "/entrar", params: { email: "paco@example.com", password: "secreto123" }
    expect(response).to redirect_to("/")
  end

  it "solo una vez: la siguiente entrada ya no vuelve ahí" do
    get "/?word=milagro"
    post "/entrar", params: { email: "paco@example.com", password: "secreto123" }
    delete "/salir"
    post "/entrar", params: { email: "paco@example.com", password: "secreto123" }
    expect(response).to redirect_to("/")
  end

  it "al crear cuenta, también vuelve ahí" do
    previous = ENV["INVITE_CODE"]
    ENV["INVITE_CODE"] = "coco-amigos"
    get "/?go=1&word=milagro&context=fue%20un%20milagro"
    post "/registro", params: { name: "Ana", email: "ana@example.com", password: "secreto123",
                                native: "en", learning: "es", fluency_level: "3", invite_code: "coco-amigos" }
    expect(response).to redirect_to("/?go=1&word=milagro&context=fue%20un%20milagro")
  ensure
    ENV["INVITE_CODE"] = previous
  end
end
