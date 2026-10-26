require "rails_helper"

# El contrato de login de la extensión (background.js#login), que venía de devise-jwt.
RSpec.describe "Login de la API", type: :request do
  let!(:user) { create(:user, email: "paco@example.com", password: "secreto123") }

  it "devuelve el JWT en el header Authorization y el email en el cuerpo" do
    post "/login", params: { user: { email: "Paco@example.com ", password: "secreto123" } }, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.headers["Authorization"]).to start_with("Bearer ")
    expect(json[:email]).to eq("paco@example.com")
  end

  it "rechaza una contraseña incorrecta sin token" do
    post "/login", params: { user: { email: "paco@example.com", password: "otra" } }, as: :json

    expect(response).to have_http_status(:unauthorized)
    expect(response.headers["Authorization"]).to be_nil
  end

  it "acepta un hash bcrypt de Devise (cost 11, sin pepper), por si se importan cuentas viejas" do
    user.update_column(:password_digest, BCrypt::Password.create("de-devise", cost: 11))
    post "/login", params: { user: { email: "paco@example.com", password: "de-devise" } }, as: :json

    expect(response).to have_http_status(:ok)
  end

  it "acepta un token con la forma de devise-jwt firmado con su secreto" do
    payload = { "sub" => user.id.to_s, "scp" => "user", "aud" => nil, "iat" => Time.now.to_i,
                "exp" => 1.day.from_now.to_i, "jti" => SecureRandom.uuid }
    token = JWT.encode(payload, ApiToken.secret, "HS256")

    get "/api/v1/my_languages", headers: { "Authorization" => "Bearer #{token}" }
    expect(response).to have_http_status(:ok)
  end

  it "cerrar sesión revoca el token" do
    headers = { "Authorization" => "Bearer #{ApiToken.issue(user)}" }
    delete "/users/logout", headers: headers
    get "/api/v1/my_languages", headers: headers

    expect(response).to have_http_status(:unauthorized)
  end

  it "sin token responde 401" do
    get "/api/v1/my_languages"
    expect(response).to have_http_status(:unauthorized)
  end
end
