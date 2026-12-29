require "rails_helper"

# Compartir una definición: buscar con otro par de idiomas (para un amigo), el link público /d/:token
# "¿te quedó claro?", y la invitación personal de un solo uso (Invitation, ?i=).
RSpec.describe "Definiciones compartidas", type: :request do
  let!(:spanish) { create(:language, :español) }
  let!(:english) { create(:language, :inglés) }
  let!(:user) { create(:user, name: "Michael King", email: "michael@example.com", password: "secreto123") }

  before do
    user.user_languages.create!(native: true, language: english)
    user.user_languages.create!(active: true, language: spanish, fluency_level: 4)
    post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
  end

  it "busca una palabra en inglés explicada en español y abre su página para compartir" do
    expect(AiDictionary).to receive(:lookup)
      .with(hash_including(word_or_phrase: "grass-fed", target_language: "Inglés", native_language: "Español"))
      .and_call_original

    post "/compartir", params: { word: "grass-fed", context: "We only buy grass-fed beef", language: "en", native: "es" }

    shared = SharedDefinition.last
    expect(response).to redirect_to("/d/#{shared.token}?nuevo=1")
    expect(shared).to have_attributes(user: user, language: english, native_language: spanish, word: "grass-fed",
                                      context: "We only buy grass-fed beef")
    expect(shared.summary["short_gloss"]).to be_present
    expect(shared.summary).not_to have_key("recommendation")
    # consultar para otro no es aprender: no te deja entrada, pero sí el registro de la consulta
    expect(CapturedTerm.count).to eq(0)
    expect(shared.captured_term).to be_nil
    expect(shared.ai_response).to have_attributes(user: user, language: english, native_language: spanish,
                                                  source: "generated", captured_term_id: nil)
    expect(shared.sense).to eq(Sense.last).and be_present
    expect(user.user_languages.count).to eq(2) # no te suma "inglés" a tus idiomas (ya es tu nativo)

    follow_redirect!
    expect(response.body).to include("aidict-share-bar", "grass-fed", "We only buy grass-fed beef",
                                     "Anyone with the link can see", # en el idioma de quien comparte (inglés), no del amigo
                                     "/compartir?context=We+only+buy+grass-fed+beef&amp;language=en&amp;native=es&amp;word=grass-fed")
    expect(shared.reload.views_count).to eq(0) # tú no cuentas como visita
  end

  it "«Todavía no se ha mandado» solo sale recién creada, y el pie de idiomas cambia también lo de quien comparte" do
    post "/compartir", params: { word: "grass-fed", language: "en", native: "es" }
    follow_redirect!
    expect(response.body).to include("Not sent yet.")
    get "/d/#{SharedDefinition.last.token}"
    expect(response.body).to include("explained in Spanish.")
    expect(response.body).not_to include("Not sent yet.")
    get "/d/#{SharedDefinition.last.token}", params: { locale: "fr" }
    expect(response.body).to include("Voici comment ton ami la verra")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".aidict-locale-switch-current").text).to eq("Français") # tu idioma, no el del amigo
    expect(page.at_css(".aidict-result").text).to include("Significado") # la definición sigue como la verá tu amigo
    expect(cookies[:locale]).to eq("fr") # y queda para todo Coco, como el pie en el resto de la app
    get "/d/#{SharedDefinition.last.token}"
    expect(response.body).to include("Voici comment ton ami la verra")
  end

  it "borrar la cuenta borra sus links, las opiniones y sus invitaciones" do
    post "/compartir", params: { word: "grass-fed", language: "en", native: "es" }
    shared = SharedDefinition.last
    shared.feedbacks.create!(helpful: true)
    shared.invitations.create!(created_by: user)

    user.destroy!
    expect([ SharedDefinition.count, SharedDefinitionFeedback.count, Invitation.count ]).to eq([ 0, 0, 0 ])
  end

  # "atroz" para un amigo que aprende inglés: «¿cómo digo?» abría en solo español, sin pestaña marcada
  it "abre en Bilingüe, con su pestaña marcada, también «¿cómo digo?»; nunca solo en el idioma nativo" do
    post "/compartir", params: { word: "grass-fed", language: "en", native: "es" }
    shared = SharedDefinition.last
    get shared_definition_path(shared.token)
    expect(response.body).to include('data-lang-view="both"', 'data-langview-default-value="both"')
    expect(response.body).to match(/aidict-langtoggle-btn--active"\s+data-langview-target="button" data-view="both"/)

    shared.update_column(:response_json, shared.response_json.merge(
      "detected_case" => "native_language",
      "translation_options" => [ { "target_phrase" => "atrocious", "native_translation" => "atroz", "fit" => "exact",
                                   "usage_note_target_lang" => "The most direct equivalent.",
                                   "usage_note_native_lang" => "El equivalente más directo." } ]))
    get shared_definition_path(shared.token)
    expect(response.body).to include('data-lang-view="both"', 'data-langview-default-value="both"',
                                     'data-langview-key-value="langViewOptions"', "The most direct equivalent.")
    expect(response.body).not_to include('data-lang-view="native"', 'data-langview-default-value="native"')
    expect(response.body).to match(/aidict-langtoggle-btn--active"\s+data-langview-target="button" data-view="both"/)
  end

  it "funciona con un idioma que no es tuyo, sin sumarlo a tus idiomas" do
    french = create(:language, :francés)
    post "/compartir", params: { word: "banco", language: "es", native: "fr" }
    expect(SharedDefinition.last).to have_attributes(language: spanish, native_language: french)

    post "/compartir", params: { word: "chouette", language: "fr", native: "es" }
    expect(SharedDefinition.last).to have_attributes(language: french, native_language: spanish)
    expect(CapturedTerm.count).to eq(0)
    expect(user.user_languages.count).to eq(2)
  end

  it "compartir lo mismo otra vez da el mismo link, sin otra consulta" do
    2.times { post "/compartir", params: { word: "grass-fed", context: "grass-fed beef", language: "en", native: "es" } }
    expect([ SharedDefinition.count, AiResponse.count, Sense.count, SenseExample.count ]).to eq([ 1, 1, 1, 1 ])
  end

  it "rechaza el mismo idioma dos veces o uno que no se ofrece" do
    post "/compartir", params: { word: "hola", language: "es", native: "es" }
    expect(response).to redirect_to(new_share_path(word: "hola", language: "es", native: "es"))
    post "/compartir", params: { word: "hola", language: "xx", native: "es" }
    expect(SharedDefinition.count).to eq(0)
  end

  it "el formulario sale en el menú del inicio, con tu idioma explicado en el que estudias, y recuerda el último par" do
    get "/"
    expect(response.body).to include('href="/compartir"')

    get "/compartir"
    expect(response.body).to include("My friend speaks", 'data-action="swap#swap"',
                                     '<option selected="selected" value="en">English</option>',
                                     'name="native"', '<option selected="selected" value="es">Español</option>')

    post "/compartir", params: { word: "chouette", language: "fr", native: "es" }
    get "/compartir"
    expect(response.body).to include('<option selected="selected" value="fr">Français</option>')
  end

  describe "la página pública" do
    let(:shared) do
      post "/compartir", params: { word: "grass-fed", context: "grass-fed beef", language: "en", native: "es" }
      delete "/salir"
      SharedDefinition.last
    end

    it "se ve sin cuenta, en el idioma de quien la recibe, con vista previa e invitación" do
      get "/d/#{shared.token}"

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include('<html lang="es">', "Michael te compartió esto", 'property="og:title" content="grass-fed"',
                              'name="robots" content="noindex, nofollow"', "solo por invitación",
                              'data-speak-lang-value="en"') # la voz, en el idioma de la palabra
      expect(body).not_to include("aidict-share-bar", "aidict-level-picker")
      expect(shared.reload.views_count).to eq(1)
    end

    it "las vistas previas de WhatsApp no cuentan como visita" do
      get "/d/#{shared.token}", headers: { "User-Agent" => "WhatsApp/2.23.20.0" }
      expect(shared.reload.views_count).to eq(0)
    end

    it "cargarla por adelantado (Chrome, Turbo) no cuenta como visita" do
      %w[Purpose Sec-Purpose X-Sec-Purpose].each { |name| get "/d/#{shared.token}", headers: { name => "prefetch;prerender" } }
      expect(shared.reload.views_count).to eq(0)
    end

    it "se abre en un iPhone que se quedó en iOS 16, y uno sin import maps recibe el aviso" do
      safari = ->(version) { "Mozilla/5.0 (iPhone; CPU iPhone OS 16_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/#{version} Mobile/15E148 Safari/604.1" }
      get "/d/#{shared.token}", headers: { "User-Agent" => safari.("16.6") }
      expect(response).to have_http_status(:ok)
      get "/d/#{shared.token}", headers: { "User-Agent" => safari.("15.6") }
      expect(response).to have_http_status(:not_acceptable)
    end

    it "«Ya tengo cuenta» entra y vuelve a la definición" do
      get "/d/#{shared.token}"
      expect(response.body).to include("/entrar?d=#{shared.token}")
      get "/entrar", params: { d: shared.token }
      post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
      expect(response).to redirect_to("/d/#{shared.token}")
    end

    # el log de verdad, no solo la lista de filtros: la llave va en la ruta y en las redirecciones
    it "el log de una visita, una opinión, una invitación y el registro no tiene ninguna llave" do
      ENV["ADMIN_EMAILS"], previous = "michael@example.com", ENV["ADMIN_EMAILS"]
      log = StringIO.new
      logger = ActiveSupport::Logger.new(log, level: :info)
      Rails.logger.broadcast_to(logger)
      post "/entrar", params: { email: "michael@example.com", password: "secreto123" }
      post "/compartir", params: { word: "grass-fed", language: "en", native: "es" }
      follow_redirect!
      shared = SharedDefinition.last
      post "/d/#{shared.token}/invitacion"
      invitation = Invitation.last
      follow_redirect!
      delete "/salir"
      get "/d/#{shared.token}", params: { i: invitation.token }
      post "/d/#{shared.token}/opinion", params: { helpful: "0" }
      get "/registro", params: { d: shared.token, i: invitation.token }
      post "/registro", params: { d: shared.token, i: invitation.token, name: "Amigo", email: "amigo@example.com",
                                  password: "secreto123", native: "es", learning: "en" }
      expect(response).to redirect_to("/bienvenida?learn=en&native=es") # la bienvenida (coco#96); al terminar, la definición

      expect(log.string).to include('Started GET "/d/[FILTERED]', 'Started POST "/d/[FILTERED]/invitacion"', "/d/[FILTERED]?nuevo=1")
      tokens = SharedDefinition.pluck(:token) + Invitation.pluck(:token)
      expect(tokens.select { |token| log.string.include?(token) }).to eq([])
    ensure
      Rails.logger.stop_broadcasting_to(logger)
      ENV["ADMIN_EMAILS"] = previous
    end

    it "los tokens del link no quedan en el log" do
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      expect(filter.filter("i" => "abc", "d" => "def", "native" => "es", "id" => "7"))
        .to eq("i" => "[FILTERED]", "d" => "[FILTERED]", "native" => "es", "id" => "7")
    end

    it "un token que no existe es 404" do
      get "/d/nada"
      expect(response).to have_http_status(:not_found)
    end

    it "sin invitación, el link no salta el código de invitación (solo preelige los idiomas en la bienvenida)" do
      ENV["INVITE_CODE"], previous = "coco-amigos", ENV["INVITE_CODE"]
      get "/registro", params: { d: shared.token }
      expect(response.body).to include("invite_code", %(name="d" id="d" value="#{shared.token}"))

      post "/registro", params: { d: shared.token, name: "Amigo", email: "amigo@example.com", password: "secreto123",
                                  native: "es", learning: "en" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(User.find_by(email: "amigo@example.com")).to be_nil
    ensure
      ENV["INVITE_CODE"] = previous
    end

    it "quien la recibe dice si le quedó clara, sin cuenta; con 👎, qué parte no" do
      get "/d/#{shared.token}"
      expect(response.body).to include("¿Te quedó claro qué significa?", 'id="shared-feedback"')

      post "/d/#{shared.token}/opinion", params: { helpful: "0" }
      feedback = shared.feedbacks.last
      expect(feedback).to have_attributes(helpful: false, note: nil, user_id: nil)
      expect(response.body).to include("¿Qué parte no te quedó clara?")

      patch "/d/#{shared.token}/opinion/#{feedback.id}", params: { note: "  No entendí lo de grass  " }
      expect(feedback.reload.note).to eq("No entendí lo de grass")
      expect(response.body).to include("¡Gracias!")

      post "/d/#{shared.token}/opinion", params: { helpful: "1" }
      expect(shared.feedbacks.order(:id).last.helpful).to be(true)
    end

    it "nadie más puede escribir la nota de una opinión ajena" do
      feedback = shared.feedbacks.create!(helpful: false)
      patch "/d/#{shared.token}/opinion/#{feedback.id}", params: { note: "spam" }
      expect(response).to have_http_status(:not_found)
      expect(feedback.reload.note).to be_nil
    end
  end

  describe "invitar al amigo (solo admins)" do
    around do |example|
      previous = ENV["ADMIN_EMAILS"], ENV["INVITE_CODE"]
      ENV["ADMIN_EMAILS"], ENV["INVITE_CODE"] = "michael@example.com", "coco-amigos"
      example.run
    ensure
      ENV["ADMIN_EMAILS"], ENV["INVITE_CODE"] = previous
    end

    let(:shared) do
      post "/compartir", params: { word: "grass-fed", context: "grass-fed beef", language: "en", native: "es" }
      SharedDefinition.last
    end

    def signup(params)
      post "/registro", params: { name: "Amigo", password: "secreto123", native: "es", learning: "en" }.merge(params)
    end

    it "cada casilla marcada es una invitación nueva; el link de la definición sigue sin invitar" do
      get "/d/#{shared.token}"
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(".aidict-share-top [data-controller=invite]").text).to include("Also invite my friend to Coco")
      expect(page.at_css(".aidict-share-bar--pinned [data-share-target=button]")).to be_present

      post "/d/#{shared.token}/invitacion"
      first = Invitation.last
      expect(response).to redirect_to("/d/#{shared.token}?i=#{first.token}")
      post "/d/#{shared.token}/invitacion"
      second = Invitation.last
      expect([ first.token, second.token, shared.token ].uniq.size).to eq(3)
      expect(first).to have_attributes(created_by_id: user.id, shared_definition_id: shared.id, redeemed_at: nil)

      get "/d/#{shared.token}?i=#{second.token}"
      # cambiar el idioma no pierde la invitación
      links = Nokogiri::HTML(response.body).css(".aidict-locale-switch a").map { |a| a["href"] }
      expect(links).to include("/d/#{shared.token}?i=#{second.token}&locale=fr")
      expect(response.body).to include("?i=#{second.token}", "checked")

      # el link público (el mismo token, reusado por snapshot!) no se vuelve invitación
      delete "/salir"
      get "/d/#{shared.token}"
      expect(response.body).to include("solo por invitación")
      expect(response.body).not_to include("te ha invitado")
    end

    it "abrirla y la vista previa de WhatsApp no la gastan; solo el registro, una vez, y vuelve a la definición" do
      post "/d/#{shared.token}/invitacion"
      invitation = Invitation.last
      delete "/salir"

      get "/d/#{shared.token}?i=#{invitation.token}", headers: { "User-Agent" => "WhatsApp/2.23.20.0" }
      get "/d/#{shared.token}?i=#{invitation.token}"
      expect(response.body).to include("Michael te ha invitado a probar Coco", "Aceptar invitación", "/registro?d=#{shared.token}&amp;i=#{invitation.token}")
      get "/registro", params: { d: shared.token, i: invitation.token }
      expect(response.body).not_to include("invite_code")
      expect(invitation.reload.redeemed_at).to be_nil

      signup(email: "amigo@example.com", d: shared.token, i: invitation.token)
      friend = User.find_by(email: "amigo@example.com")
      # primero la bienvenida (coco#96), con los idiomas de la definición preelegidos; al terminar, la definición
      expect(response).to redirect_to("/bienvenida?learn=#{shared.language.code}&native=#{shared.native_language.code}")
      get response.location
      expect(response.body).to include(%(value="#{shared.language.code}"))
      expect(session[:after_onboarding]).to eq("/d/#{shared.token}")
      expect(invitation.reload).to have_attributes(redeemed_by_id: friend.id)
      expect(invitation.redeemed_at).to be_present

      delete "/salir"
      get "/d/#{shared.token}?i=#{invitation.token}"
      expect(response.body).to include("solo por invitación") # la definición se sigue viendo
      signup(email: "otro@example.com", d: shared.token, i: invitation.token)
      expect(response).to have_http_status(:unprocessable_content)
      expect(User.find_by(email: "otro@example.com")).to be_nil
    end

    it "si dos registros llegan a la vez, solo uno la gasta (y el otro no crea cuenta)" do
      post "/d/#{shared.token}/invitacion"
      invitation = Invitation.last
      delete "/salir"
      # el otro registro la gastó entre que se cargó y se guardó
      allow_any_instance_of(Invitation).to receive(:redeem!).and_return(false)

      signup(email: "amigo@example.com", i: invitation.token)
      expect(response).to have_http_status(:unprocessable_content)
      expect(User.find_by(email: "amigo@example.com")).to be_nil
    end

    it "redeem! es atómico" do
      invitation = Invitation.create!(created_by: user)
      other = create(:user)
      expect(invitation.redeem!(other)).to be(true)
      expect(Invitation.find(invitation.id).redeem!(user)).to be(false)
      expect(invitation.reload.redeemed_by_id).to eq(other.id)
    end

    it "quien no es admin no ve la casilla ni puede invitar" do
      ENV["ADMIN_EMAILS"] = "otra@example.com"
      get "/d/#{shared.token}"
      expect(response.body).not_to include("Also invite my friend")
      post "/d/#{shared.token}/invitacion"
      expect(response).to have_http_status(:not_found)
      expect(Invitation.count).to eq(0)
    end
  end
end
