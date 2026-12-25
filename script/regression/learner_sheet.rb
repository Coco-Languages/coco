# Una respuesta tal como la ve quien aprende, en texto: sale de las vistas de la app (dictionary/_term_head y
# _result, vista bilingüe), en el idioma de su interfaz. Lo que la app no enseña no aparece. Para juzgar a ciegas.
module LearnerSheet
  LABELS = { ".aidict-term" => "Entrada", ".aidict-here" => nil, ".aidict-gloss-translation" => "Traducción",
             ".aidict-gloss-sense" => "Seña", ".aidict-usage" => "Avisos", ".aidict-level" => "Nivel", ".aidict-notice" => "Nota de la app" }.freeze
  # la definición: cada párrafo en su idioma, los rótulos de la app y los ejemplos, en el orden de la pantalla
  BODY = ".aidict-label, .lv-target, .lv-native, li, .aidict-notice, .aidict-options > *".freeze

  def self.text(data, spec)
    I18n.with_locale(spec["native"]) { new_sheet(data, spec).join("\n") }
  end

  def self.new_sheet(data, spec)
    searched = CaptureSearch.normalized_term(spec["word"])
    # sin nivel de quien mira: "para tu mazo" o "para después" depende de la persona, no de la respuesta
    summary = TermSummary.for_head(data, searched, Struct.new(:fluency_level).new(nil))
    term = summary["term"]
    seen = data["detected_case"] == "target_language" ? TermSummary.seen(data, searched, term) : {}
    language = Struct.new(:language).new(Struct.new(:code).new(spec["target"]))
    head = render("term_head", language, summary: summary, response: data, seen: seen, public: true)
    body = render("result", language, response: data, term: nil, card_params: {})

    lines = LABELS.flat_map do |css, label|
      head.css(css).filter_map do |node|
        text = css == ".aidict-term" ? [ node, head.at_css(".aidict-term-form") ].compact.map { |n| clean(n) }.join(" ") : pieces(node)
        [ label, text ].compact.join(": ") if text.present?
      end
    end
    lines << notice(data, searched, seen)
    lines << "Nota de la app: #{I18n.t('dictionary.no_context')}" if spec["sentence"].blank? && data["detected_case"] == "target_language"
    lines += body.css(BODY).reject { |n| n.ancestors.any? { |a| a.name == "li" } }.filter_map do |node|
      text = pieces(node)
      text = "Ejemplo: #{text}" if node.name == "li"
      text.presence
    end
    lines.compact_blank.map { |line| "  - #{line}" }
  end

  # la misma regla que terms/show: "Buscaste X, pero aquí forma parte de Y"
  def self.notice(data, searched, seen)
    unit = data["analyzed_unit"].to_s.strip
    return if unit.blank? || searched.casecmp?(unit) || seen.dig("here", "text").to_s.downcase.include?(searched.downcase)

    key = unit.downcase.include?(searched.downcase) ? "searched_phrase_html" : "searched_unit_html"
    "Nota de la app: #{ActionController::Base.helpers.strip_tags(I18n.t(key, scope: 'terms.show', searched: searched, unit: unit))}"
  end

  def self.render(partial, language, **locals)
    view = ApplicationController.new.tap { |c| c.request = ActionDispatch::Request.new(Rack::MockRequest.env_for("/")) }.view_context
    view.define_singleton_method(:current_language) { language }
    Nokogiri::HTML5.fragment(view.render(partial: "dictionary/#{partial}", locals: locals)).tap { |html| html.css("button, form, select, .aidict-tip-icon, .aidict-level-note").each(&:remove) }
  end

  # "texto — traducción": los hijos con texto, separados
  def self.pieces(node)
    children = node.element_children.map { |n| clean(n) }.compact_blank
    children.size > 1 ? children.join(" — ") : clean(node)
  end

  def self.clean(node) = node.text.squish
end
