require "rails_helper"

# POST /admin/sql: solo lectura, con su propio rol (ReadonlySql). Sin transacción de test: el rol
# y sus permisos tienen que verse desde la otra conexión.
RSpec.describe "Admin: SQL de solo lectura", type: :request do
  self.use_transactional_tests = false

  token = "token-de-prueba-123"
  let(:token) { token }

  before(:all) do
    ReadonlySql.setup_role!(token)
    @language = Language.create!(name: "Prueba", code: "zz")
  end

  after(:all) { @language.destroy }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("READONLY_SQL_TOKEN").and_return(token)
  end

  def run_sql(sql, as: token)
    post "/admin/sql", params: { sql: sql }, headers: { "Authorization" => "Bearer #{as}" }
    response.parsed_body
  end

  it "devuelve columnas y filas" do
    body = run_sql("SELECT count(*) AS n FROM languages;")
    expect(response).to have_http_status(:ok)
    expect(body).to include("columns" => [ "n" ], "row_count" => 1, "truncated" => false)
  end

  it "corta en MAX_ROWS" do
    body = run_sql("SELECT generate_series(1, #{ReadonlySql::MAX_ROWS + 5}) AS i")
    expect(body["rows"].size).to eq(ReadonlySql::MAX_ROWS)
    expect(body).to include("row_count" => ReadonlySql::MAX_ROWS + 5, "truncated" => true)
  end

  it "ve users sin correo ni contraseña" do
    run_sql("SELECT id, time_zone FROM users")
    expect(response).to have_http_status(:ok)
    %w[email password_digest *].each do |column|
      expect(run_sql("SELECT #{column} FROM users")["error"]).to match(/permission denied/)
    end
  end

  it "no escribe, ni escapándose de la transacción" do
    expect(run_sql("DELETE FROM languages")["error"]).to match(/read-only|permission denied/)
    expect(run_sql("COMMIT; DELETE FROM languages")["error"]).to be_present
    expect(run_sql("COMMIT; BEGIN READ WRITE; DELETE FROM languages")["error"]).to match(/permission denied/)
    expect(run_sql("SELECT set_config('default_transaction_read_only', 'off', false)")["error"]).to be_nil
    expect(run_sql("UPDATE languages SET name = name")["error"]).to match(/read-only|permission denied/)
    expect(Language.exists?(@language.id)).to be(true)
  end

  it "es 404 sin token, con otro token o sin READONLY_SQL_TOKEN" do
    run_sql("SELECT 1", as: "otro")
    expect(response).to have_http_status(:not_found)
    post "/admin/sql", params: { sql: "SELECT 1" }
    expect(response).to have_http_status(:not_found)
    allow(ENV).to receive(:[]).with("READONLY_SQL_TOKEN").and_return(nil)
    run_sql("SELECT 1")
    expect(response).to have_http_status(:not_found)
  end
end
