require "rails_helper"

# La vista previa de un PR en Railway (Coco.preview?): llaves propias, sin IA, cuenta de prueba.
RSpec.describe "Vista previa de un PR", type: :request do
  def with_env(vars)
    old = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    old.each { |k, v| ENV[k] = v }
  end

  it "es vista previa en cualquier entorno de Railway menos producción" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89", "COCO_PREVIEW" => nil) { expect(Coco.preview?).to be true }
    with_env("RAILWAY_ENVIRONMENT_NAME" => "production", "COCO_PREVIEW" => nil) { expect(Coco.preview?).to be false }
    with_env("RAILWAY_ENVIRONMENT_NAME" => nil, "COCO_PREVIEW" => nil) { expect(Coco.preview?).to be false }
    with_env("RAILWAY_ENVIRONMENT_NAME" => nil, "COCO_PREVIEW" => "1") { expect(Coco.preview?).to be true }
  end

  it "firma con llaves que no sirven en producción" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      expect(Coco.preview_secret("prod-key")).not_to eq("prod-key")
      with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-90") do
        expect(Coco.preview_secret("prod-key")).not_to eq(Coco.preview_secret("otra"))
      end
    end

    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89", "JWT_SECRET" => "prod-jwt") do
      expect(ApiToken.secret).to eq(Rails.application.secret_key_base)
      token = ApiToken.issue(create(:user))
      with_env("RAILWAY_ENVIRONMENT_NAME" => "production") do
        expect(ApiToken.user_for("Bearer #{token}")).to be_nil
      end
    end
  end

  it "no usa la llave de la IA" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89", "ANTHROPIC_API_KEY" => "sk-real") do
      expect(AiDictionary.api_key).to be_nil
    end
  end

  it "la entrada dice con qué cuenta entrar, y la app real no" do
    with_env("RAILWAY_ENVIRONMENT_NAME" => "coco-pr-89") do
      get login_path
      expect(response.body).to include("dev@coco.test", "preview-chip")
    end
    get login_path
    expect(response.body).not_to include("dev@coco.test", "preview-chip")
  end

  it "siembra la cuenta de prueba con palabras en la lista y cartas, sin repetir" do
    2.times { load Rails.root.join("db/seeds.rb") }

    user = User.find_by!(email: "dev@coco.test")
    learning = user.user_languages.find_by!(active: true)
    expect(learning.captured_terms.count).to eq(5)
    expect(learning.captured_terms.where(state: :learned).count).to eq(3)
    expect(learning.flashcards.count).to eq(3)
    expect(learning.flashcards.due.count).to eq(2)
  end
end
