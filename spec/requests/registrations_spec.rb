require "rails_helper"

RSpec.describe "Registro", type: :request do
  let(:params) do
    { name: "Paco", email: "Paco@Example.com", password: "secreto123", native: "es", learning: "en",
      fluency_level: "3", invite_code: "coco-amigos" }
  end

  around do |example|
    previous = ENV["INVITE_CODE"]
    ENV["INVITE_CODE"] = "coco-amigos"
    example.run
    ENV["INVITE_CODE"] = previous
  end

  it "crea la cuenta con su idioma nativo y el que aprende, y entra" do
    post "/registro", params: params

    expect(response).to redirect_to("/")
    user = User.find_by(email: "paco@example.com")
    expect(user.native_language.code).to eq("es")
    expect(user.active_language.language.code).to eq("en")
    expect(user.active_language.fluency_level).to eq(3)

    get "/"
    expect(response).to have_http_status(:ok) # ya tiene sesión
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

  it "rechaza el mismo idioma como nativo y meta" do
    post "/registro", params: params.merge(learning: "es")
    expect(User.count).to eq(0)
  end

  it "rechaza un correo repetido sin dejar idiomas sueltos" do
    create(:user, email: "paco@example.com")
    post "/registro", params: params
    expect(response).to have_http_status(:unprocessable_content)
    expect(UserLanguage.count).to eq(0)
  end

  it "la cuenta nueva entra también desde la extensión" do
    post "/registro", params: params
    post "/login", params: { user: { email: "paco@example.com", password: "secreto123" } }, as: :json
    expect(response.headers["Authorization"]).to start_with("Bearer ")
  end
end
