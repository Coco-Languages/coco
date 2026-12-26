require "rails_helper"

# "pie" (el del cuerpo) y "pie" (el pastel) son dos cosas que aprender
# (coco-hq, git show 203aa58:docs/auditoria-diccionario.md, E1).
RSpec.describe "Qué significa y cómo digo", type: :request do
  let!(:es) { create(:language, :español) }
  let!(:en) { create(:language, :inglés) }
  let(:user) { create(:user, password: "secreto123") }
  let(:headers) { { "Authorization" => "Bearer #{ApiToken.issue(user)}" } }
  let(:foot) { AiDictionary.test_data("pie") }
  let(:cake) do
    foot.merge("detected_case" => "native_language", "lemma" => nil, "meaning" => nil, "frequency_level" => 5,
               "short_gloss" => { "translation" => "", "disambiguator" => "" },
               "translation_options" => [ { "target_phrase" => "pastel", "native_translation" => "pie", "fit" => "exact", "region" => "México" } ])
  end

  before do
    user.user_languages.create!(native: true, language: en)
    user.user_languages.create!(active: true, native: false, language: es)
  end

  def search(answer, mode, context: nil)
    allow(AiDictionary).to receive(:lookup) do |&on_head|
      on_head&.call(answer.slice(*AiDictionary::HEAD_KEYS))
      AiDictionary::Result.new(answer.deep_dup, {})
    end
    post "/api/v1/ai_dictionary/search", params: { word_or_phrase: "pie", context_sentence: context, mode_hint: mode }, headers: headers
    CapturedTerm.find(JSON.parse(response.body)["captured_term"]["id"])
  end

  it "cada una tiene su entrada, su nota, su estado y sus cartas" do
    understand = search(foot, "meaning")
    say = search(cake, "expression")
    expect([ understand.kind, say.kind ]).to eq(%w[meaning how_to_say])
    expect(understand).not_to eq(say)

    understand.update!(note: "me duele")
    understand.add_to_list!
    expect(say.reload).to have_attributes(note: nil, state: "captured")
    expect(TermSummary.for(say, user.active_language)).to include("detected_case" => "native_language", "times_seen" => 1)
    expect(TermSummary.for(understand, user.active_language)).to include("detected_case" => "target_language", "times_seen" => 1)

    card = say.flashcards.create!(user: user, language: es, source_response: say.search_response, card_type: :term_translation,
                                  front: "pie", back: "pastel", extra: { "option" => "pastel" })
    expect(card.region).to eq("México")
    # y no salen como duplicadas en la revisión de calidad
    ENV["ADMIN_EMAILS"], before = user.email, ENV["ADMIN_EMAILS"]
    post "/entrar", params: { email: user.email, password: "secreto123" }
    get "/admin/busquedas"
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("duplicate entry")
  ensure
    ENV["ADMIN_EMAILS"] = before
  end

  it "manda lo que detectó la IA, no la pestaña: la equivocada cae en la misma entrada" do
    say = search(cake, "expression")
    expect(search(cake, "meaning", context: "I ate pie.")).to eq(say)
    understand = search(foot, "meaning")
    expect(search(foot, "expression", context: "Me duele el pie.")).to eq(understand)
    expect(user.captured_terms.count).to eq(2)
  end

  it "la banda que se adelanta en la cabeza es la de su propia entrada" do
    search(foot.merge("frequency_level" => 1), "meaning")
    say = search(cake, "expression")
    expect(say.frequency_level).to eq(5)
    heads = []
    allow(AiDictionary).to receive(:lookup) do |&on_head|
      on_head.call(cake.merge("frequency_level" => 6).slice(*AiDictionary::HEAD_KEYS))
      AiDictionary::Result.new(cake.merge("frequency_level" => 6), {})
    end
    CaptureSearch.new(user_language: user.active_language, native_language: en,
                      params: { word_or_phrase: "pie", context_sentence: "I ate pie.", mode_hint: "expression" }).call { |head| heads << head }
    expect(heads.sole["frequency_level"]).to eq(5)
  end
end
