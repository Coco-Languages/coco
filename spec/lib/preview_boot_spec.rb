require "rails_helper"
require "open3"
require "json"

# Lo que Rails usa de verdad al arrancar: un proceso aparte por caso, en production, con llaves de
# mentira. Cambiar ENV dentro de este proceso no sirve: secret_key_base ya quedó fijado al arrancar.
RSpec.describe "Arranque de la vista previa de un PR" do
  PROBE = <<~RUBY.freeze
    require "json"
    puts({ "secret_key_base" => Rails.application.secret_key_base, "jwt" => ApiToken.secret,
           "env_left" => Coco::PRODUCTION_SECRETS.select { |k| ENV.key?(k) },
           "ai" => AiDictionary.api_key }.to_json)
  RUBY

  def boot(env)
    base = { "RAILS_ENV" => "production", "DATABASE_URL" => "postgres://nadie@127.0.0.1:1/ninguna",
             "COCO_PREVIEW" => nil, "RAILS_MASTER_KEY" => nil, "SECRET_KEY_BASE_DUMMY" => nil,
             "SECRET_KEY_BASE" => "llave-prod", "ANTHROPIC_API_KEY" => "sk-prod", "READONLY_SQL_TOKEN" => "sql-prod" }
    out, err, status = Open3.capture3(base.merge(env), Rails.root.join("bin/rails").to_s, "runner", PROBE,
                                      chdir: Rails.root.to_s)
    raise "no arrancó: #{err}" unless status.success?

    JSON.parse(out.lines.last)
  end

  it "en una vista previa no queda ninguna llave de producción, con o sin JWT_SECRET" do
    [ { "JWT_SECRET" => "jwt-prod" }, { "JWT_SECRET" => nil } ].each do |jwt|
      run = boot({ "RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89" }.merge(jwt))

      expect(run["secret_key_base"]).not_to eq("llave-prod")
      expect(run["jwt"]).to eq(run["secret_key_base"])
      expect(run["jwt"]).not_to eq("jwt-prod")
      expect(run["env_left"]).to eq([])
      expect(run["ai"]).to be_nil
    end
  end

  it "cada arranque de una vista previa tiene su propia llave" do
    first = boot("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89")["secret_key_base"]
    other = boot("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-90")["secret_key_base"]
    expect(first).not_to eq(other)
  end

  it "producción sigue usando sus llaves" do
    run = boot("RAILWAY_ENVIRONMENT_NAME" => "production", "JWT_SECRET" => "jwt-prod")
    expect(run["secret_key_base"]).to eq("llave-prod")
    expect(run["jwt"]).to eq("jwt-prod")
    expect(run["ai"]).to eq("sk-prod")
  end
end
