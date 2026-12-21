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

  it "COCO_PREVIEW no enciende la vista previa en ningún entorno de Railway, producción incluida" do
    %w[production coco-pr-89].each do |name|
      with_env("RAILWAY_ENVIRONMENT_NAME" => name, "COCO_PREVIEW" => "1") do
        expect { Coco.preview? }.to raise_error(/COCO_PREVIEW solo vale en local/)
        expect { PreviewDatabase.check! }.to raise_error(/COCO_PREVIEW solo vale en local/)
      end
    end
  end

  it "firma los tokens con la llave de la app, nunca con JWT_SECRET" do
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
    expect(learning.captured_terms.where(state: :on_list).where.not(listed_at: nil).count).to eq(2)
    expect(learning.flashcards.count).to eq(3)
    expect(learning.flashcards.due.count).to eq(2)
    expect(UserText.where(user: user).count).to eq(1)
  end

  it "contesta las palabras de muestra con respuestas reales, y cualquier otra con la genérica" do
    salgo = AiDictionary.preview_answer("Salgo").data
    expect(salgo).to include("lemma" => "salir", "form_translation" => "I leave", "region" => nil)
    expect(salgo.dig("short_gloss", "translation")).to eq("leave, go out")
    expect(salgo.dig("meaning", "target_language_version", "example_sentences").first)
      .to eq("sentence" => "Ella sale de casa.", "translation" => "She leaves the house.")

    hueva = AiDictionary.preview_answer("echar la hueva").data
    expect(hueva).to include("region" => "México", "register" => %w[colloquial slang], "form_translation" => nil)

    # todas las de producción, por su lema, aunque se escriba con otras mayúsculas o en NFD (Mac)
    expect(AiDictionary.preview_answer("Cámara de Representantes".unicode_normalize(:nfd)).data["lemma"])
      .to eq("Cámara de Representantes")
    expect(AiDictionary.preview_answer("a la verga").data["register"]).to eq(%w[vulgar slang])

    expect(AiDictionary.preview_answer("ventana")).to be_nil
  end
end
