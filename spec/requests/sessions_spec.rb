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

  it "el token dura un año" do
    post "/login", params: { user: { email: "paco@example.com", password: "secreto123" } }, as: :json
    payload = ApiToken.decode(response.headers["Authorization"])

    expect(Time.at(payload["exp"])).to be_within(1.day).of(1.year.from_now)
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

# La PWA de iPhone borra las cookies sin fecha cada vez que iOS cierra la app.
RSpec.describe "Sesión de la web", type: :request do
  let!(:user) { create(:user, email: "paco@example.com", password: "secreto123") }

  before do
    create(:user_language, :student, user: user)
    user.user_languages.create!(native: true, language: create(:language, :inglés))
  end

  def session_cookie
    Array(response.headers["Set-Cookie"]).join("\n").lines.find { |c| c.start_with?("_coco_session=") }
  end

  it "la cookie dura un año y se renueva en cada visita" do
    post "/entrar", params: { email: "paco@example.com", password: "secreto123" }
    expect(session_cookie).to match(/expires=/i)
    expires = Time.httpdate(session_cookie[/expires=([^;]+)/i, 1])
    expect(expires).to be_within(1.day).of(1.year.from_now)

    get "/lista"
    expect(response).to have_http_status(:ok)
    expect(session_cookie).to match(/expires=/i)
  end
end
