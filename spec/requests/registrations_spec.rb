require "rails_helper"

# Crear cuenta (Bienvenida v4): solo nombre, correo, contraseña y código. Los idiomas van después, en
# la bienvenida (spec/requests/onboarding_spec.rb).
RSpec.describe "Registro", type: :request do
  let(:params) { { name: "Paco", email: "Paco@Example.com", password: "secreto123", invite_code: "coco-amigos" } }

  around do |example|
    previous = ENV["INVITE_CODE"]
    ENV["INVITE_CODE"] = "coco-amigos"
    example.run
    ENV["INVITE_CODE"] = previous
  end

  it "muestra los campos de Paco: nombre, correo, contraseña con Mostrar y código" do
    get "/registro", params: { locale: "en" }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("h1").text).to eq("Create your account")
    expect(page.css(".cc-field-label").map(&:text)).to eq(["Name", "Email", "Password", "Invite code"])
    expect(page.at_css("button.ob-show-pw").text).to eq("Show")
    expect(response.body).not_to include("Terms") # sin páginas legales todavía
    expect(page.at_css(".tabbar")).to be_nil
  end

  it "crea la cuenta sin idiomas y lleva a la bienvenida" do
    post "/registro", params: params

    expect(response).to redirect_to("/bienvenida")
    user = User.find_by(email: "paco@example.com")
    expect(user.user_languages).to be_empty
    get "/"
    expect(response).to redirect_to("/bienvenida") # hasta terminarla
  end

  it "el código no distingue mayúsculas (el campo de Paco las pone)" do
    post "/registro", params: params.merge(invite_code: "COCO-AMIGOS")
    expect(User.count).to eq(1)
  end

  it "sin el código correcto no crea nada" do
    post "/registro", params: params.merge(invite_code: "otro")
    expect(response).to have_http_status(:unprocessable_content)
    expect(User.count).to eq(0)
  end

  it "sin INVITE_CODE configurado, el registro está cerrado" do
    ENV["INVITE_CODE"] = ""
    post "/registro", params: params
    expect(User.count).to eq(0)
  end

  it "rechaza un correo repetido" do
    create(:user, email: "paco@example.com")
    post "/registro", params: params
    expect(response).to have_http_status(:unprocessable_content)
    expect(User.count).to eq(1)
  end

  it "la cuenta nueva entra también desde la extensión" do
    post "/registro", params: params
    post "/login", params: { user: { email: "paco@example.com", password: "secreto123" } }, as: :json
    expect(response.headers["Authorization"]).to start_with("Bearer ")
  end
end
