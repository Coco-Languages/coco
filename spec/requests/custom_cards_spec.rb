require "rails_helper"

# Carta propia (coco-hq/docs/carta-propia.md): el "+" de abajo a la derecha.
RSpec.describe "Carta propia", type: :request do
  let!(:user) { create(:user, email: "michael@example.com", password: "secreto123") }
  let!(:role) { create(:user_language, :student, user: user) }

  before do
    user.user_languages.create!(native: true, language: create(:language, :inglés))
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  let(:card) { { front: "I came unprepared", back: "No vine preparado", hint: "venir", note: "de la llamada con Paco" } }

  it "el + sale en todas las páginas menos en la de la carta propia" do
    get "/lista"
    expect(response.body).to include('tabbar-add', 'href="/cartas/nueva"')

    get "/cartas/nueva"
    expect(response.body).not_to include('tabbar-add')
  end

  it "sin revisión, se guarda tal cual: pista y nota en extra, sin entrada" do
    expect(CardReview).not_to receive(:review)
    post "/cartas/nueva", params: card
    expect(response).to redirect_to("/cartas/nueva")

    created = role.flashcards.last
    expect(created).to have_attributes(card_type: "custom", captured_term_id: nil, front: "I came unprepared", back: "No vine preparado")
    expect(created.extra.except("review")).to eq("hint" => "venir", "note" => "de la llamada con Paco")
    expect(created.extra["review"]).to eq("checked" => false, "first_saved" => card.stringify_keys)
    expect(created.note).to eq("de la llamada con Paco")
  end

  it "sin frente o dorso no se guarda y vuelve con lo escrito, sin pasarlo por la URL" do
    post "/cartas/nueva", params: { front: "algo", back: " " }
    expect(role.flashcards.count).to eq(0)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("algo", "can&#39;t be empty")
  end

  it "el texto de la carta no va a los logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("front" => "a", "back" => "b", "hint" => "c", "note" => "d", "revision" => "{}", "extra" => { "note" => "d" }, "hints_used" => "1")
    expect(filtered).to eq(%w[front back hint note revision extra].index_with("[FILTERED]").merge("hints_used" => "1"))
  end

  it "si la IA falla, se guarda tal cual y no dice que Coco la revisó" do
    allow(CardReview).to receive(:review).and_return("ok" => true, "reason" => nil, "card" => card.stringify_keys, "meta" => { "error" => "Net::ReadTimeout" })
    post "/cartas/nueva", params: card.merge(revisar: "1")
    expect(role.flashcards.last.extra["review"]).to include("checked" => false, "meta" => { "error" => "Net::ReadTimeout" })
    follow_redirect!
    expect(response.body).to include("Coco couldn&#39;t check it this time")
    expect(response.body).not_to include("found nothing to change")
  end

  it "una carta larguísima se guarda y avisa, sin desbordar la cookie de sesión" do
    post "/cartas/nueva", params: { front: "¿Qué? " * 1_000, back: "Así. " * 1_000 }
    expect(response).to redirect_to("/cartas/nueva")
    expect(role.flashcards.last.front.size).to be > 5_000
    follow_redirect!
    expect(response.body).to include("Card added to your deck", "...")
    delete "/cartas/#{role.flashcards.last.id}"
    expect(response).to redirect_to("/estudiar")
  end

  it "una revisión rota no impide guardar la carta" do
    post "/cartas/nueva", params: card.merge(elegida: "tuya", revision: "{no es json")
    expect(role.flashcards.last.extra["review"]).to include("checked" => false)
  end

  it "con revisión y nada que cambiar, se guarda y lo apunta" do
    post "/cartas/nueva", params: card.merge(revisar: "1")
    expect(role.flashcards.last.extra["review"]).to eq(
      "ok" => true, "meta" => { "model" => "test" }, "checked" => true, "prompt_version" => CardReview::PROMPT_VERSION,
      "draft" => card.stringify_keys, "first_saved" => card.stringify_keys
    )
    follow_redirect!
    expect(response.body).to include("Coco checked it")
  end

  context "si Coco sugiere un cambio" do
    before do
      allow(CardReview).to receive(:review).and_return(
        "ok" => false, "reason" => "Se dice «no vine preparado».",
        "card" => { "front" => "I came unprepared", "back" => "No vine preparado", "hint" => "venir", "note" => nil },
        "meta" => { "model" => "claude-haiku-5-5" }
      )
    end

    it "muestra la tuya y la de Coco, sin guardar nada" do
      post "/cartas/nueva", params: card.merge(back: "No vine preparada para", revisar: "1")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Coco suggests a change", "Se dice «no vine preparado».", "No vine preparada para", "Use Coco&#39;s")
      expect(response.body).to include("&quot;draft&quot;:{&quot;front&quot;:&quot;I came unprepared&quot;,&quot;back&quot;:&quot;No vine preparada para&quot;")
      expect(role.flashcards.count).to eq(0)
    end

    it "eliges una: se guarda sin otra revisión y apunta cuál elegiste" do
      draft = card.merge(back: "No vine preparada para").stringify_keys
      revision = { "ok" => false, "reason" => "Se dice «no vine preparado».", "suggested" => { "back" => "No vine preparado" }, "draft" => draft }.to_json
      # la de Coco, retocada antes de guardar: first_saved dice lo que de verdad se guardó
      post "/cartas/nueva", params: card.merge(back: "No vine preparado, perdón", elegida: "coco", revision: revision)
      created = role.flashcards.last
      expect(created.back).to eq("No vine preparado, perdón")
      expect(created.extra["review"]).to include(
        "ok" => false, "chosen" => "coco", "checked" => true, "prompt_version" => CardReview::PROMPT_VERSION, "draft" => draft,
        "first_saved" => include("back" => "No vine preparado, perdón")
      )
      expect(CardReview).not_to have_received(:review)
    end
  end

  it "al estudiar: la pista es tuya (quita «Acerté fácil») y la nota sale en el dorso" do
    post "/cartas/nueva", params: card
    get "/estudiar"
    expect(response.body).to include("I came unprepared", "Your hint", "venir", "de la llamada con Paco")
    created = role.flashcards.last
    expect(CardHints.grade(created, "easy", 1)).to eq([ "good", 1 ])
  end

  it "editar cambia la pista y la nota de la carta" do
    post "/cartas/nueva", params: card
    created = role.flashcards.last
    get "/cartas/#{created.id}/editar"
    expect(response.body).to include("venir")
    patch "/cartas/#{created.id}", params: { front: created.front, back: created.back, hint: "", note: "nueva nota" }
    expect(created.reload.extra.except("review")).to eq("note" => "nueva nota")
    # editar no toca la historia: first_saved sigue siendo la carta del primer día
    expect(created.extra["review"]["first_saved"]).to eq(card.stringify_keys)
  end
end
