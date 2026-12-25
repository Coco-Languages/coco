# Órdenes de generación para bin/compare: el mismo prompt con los campos del schema en otro orden (el
# modelo escribe en el orden del schema), sin tocar la app. "claude-sonnet-5-5#hoy" es la app tal cual.
# Cada experimento define los suyos en orders/*.rb y se mide con lo mismo: los casos, los tiempos y la
# lectura a ciegas (coco-hq/docs/calidad-de-acepciones.md, sección 5).
module Orders
  # schema, prompt: lo que se manda. phrase: campos que deben estar cerrados para mostrar la frase de la
  # oración y su traducción. option: lo mismo, dentro de una opción de "¿cómo digo?".
  # message: líneas que se agregan al mensaje de la búsqueda (con dos argumentos, el mensaje ya cambiado). prompt y message pueden recibir también la búsqueda
  # (los argumentos de AiDictionary.lookup), para lo que cambia según el idioma.
  Order = Struct.new(:name, :schema, :prompt, :phrase, :option, :message, keyword_init: true) do
    def prompt_for(text, search) = prompt.arity == 1 ? prompt.call(text) : prompt.call(text, search)
    def message_for(text, search) = message.arity == 1 ? [ text, message.call(search) ].compact.join("\n") : message.call(text, search)
  end

  HEAD = AiDictionary::HEAD_KEYS
  WARNING = %w[registers region].freeze
  ALL = {}

  def self.define(name, schema: AiDictionary::OUTPUT_SCHEMA, prompt: ->(text) { text }, phrase: HEAD, option: %w[target_phrase native_translation fit], message: nil)
    ALL[name] = Order.new(name: name, schema: schema, prompt: prompt, phrase: phrase, option: option, message: message)
  end

  # El mismo objeto con `keys` primero, en ese orden, y los demás como estaban. `add`: campos nuevos.
  def self.reorder(object, keys, add: {})
    properties = object[:properties].merge(add)
    keys = keys.map(&:to_sym)
    raise ArgumentError, "No están en el schema: #{keys - properties.keys}" if (keys - properties.keys).any?

    order = keys + (properties.keys - keys)
    object.merge(properties: order.index_with { |k| properties[k] }, required: order.map(&:to_s))
  end

  # Agrega texto al prompt justo antes de `anchor`; si el prompt cambió y el ancla ya no está, avisa
  def self.insert(prompt, anchor, text)
    raise ArgumentError, "El prompt ya no trae #{anchor.inspect}" unless prompt.scan(anchor).one?

    prompt.sub(anchor) { "#{text}#{anchor}" }
  end

  define "hoy"

  # Dónde termina de escribirse cada valor del JSON: { "lemma" => 120, "translation_options.0.fit" => 310 }.
  # En caracteres del texto; sirve también con el JSON a medias.
  class Offsets
    def self.of(text) = new(text).ends

    attr_reader :ends

    def initialize(text)
      @scan = StringScanner.new(text)
      @ends = {}
      value(nil)
    end

    private

    # true si el valor se cerró
    def value(path)
      @scan.skip(/\s*/)
      closed = if @scan.skip(/\{/) then members(path, /\}/) { |_| key }
      elsif @scan.skip(/\[/) then members(path, /\]/) { |i| i }
      else @scan.skip(/"(?:[^"\\]|\\.)*"|-?\d[\d.eE+-]*(?=[\s,}\]])|true|false|null/m)
      end
      @ends[path] = @scan.charpos if closed && path
      closed
    end

    def members(path, close)
      (0..).each do |i|
        return true if @scan.skip(/[\s,]*#{close}/)

        @scan.skip(/[\s,]*/)
        name = yield(i) or return false
        return false unless value([ path, name ].compact.join("."))
      end
    end

    def key
      @scan[1] if @scan.skip(/"((?:[^"\\]|\\.)*)"\s*:/)
    end
  end

  # Lo que ve quien busca, y a los cuántos segundos. arrivals: [[segundos, texto hasta ahí]...]
  #   first    lo primero útil: la primera opción exact, o la frase traducida (la seña, si no hay frase o la app
  #            no la enseña: ver phrase_shown?)
  #   warning  cuándo se sabe si eso mismo es vulgar o regional. Si llega después que first, hubo un rato
  #            sin aviso
  #   gloss    seña y etiquetas completas (solo «¿qué quiere decir?»)
  def self.milestones(order, arrivals, search = {})
    text = arrivals.last&.last.to_s
    data = JSON.parse(text)
    ends = Offsets.of(text)
    at = lambda do |paths|
      offset = paths.map { |p| ends.fetch(p) }.max
      arrivals.find { |_, seen| seen.size >= offset }.first.round(2)
    end

    if data["detected_case"] == "native_language"
      first = Array(data["translation_options"]).index { |op| op["fit"] == "exact" }
      return { "first" => at.(ends.keys), "warning" => at.(ends.keys), "waited" => true } unless first # sin exact, espera a todas

      path = ->(fields) { fields.map { |f| "translation_options.#{first}.#{f}" } }
      { "first" => at.(path.(order.option)), "warning" => at.(path.(WARNING)) }
    else
      gloss = at.(HEAD)
      phrase = phrase_shown?(data, search) ? at.(order.phrase) : gloss
      { "first" => phrase, "warning" => [ phrase, at.(%w[register region]) ].max, "gloss" => gloss }
    end
  end

  # ¿La app enseña la frase traducida? No si copia la oración sin traducirla (coco#112) ni si la
  # pantalla no la pone (TermSummary.seen). Lo que no se ve no puede contar como lo primero útil
  def self.phrase_shown?(data, search)
    shown = AiDictionary.without_untranslated_form(data, search[:context_sentence])
    return false if shown["form_translation"].blank?
    return true unless search[:word_or_phrase]

    searched = CaptureSearch.normalized_term(search[:word_or_phrase])
    term = CaptureSearch.normalized_term(shown["lemma"].presence || shown["analyzed_unit"].presence || searched)
    seen = TermSummary.seen(shown, searched, term)
    seen["form_translation"].present? || seen["here"].present?
  end

  # Cambia el orden de una búsqueda y anota cuándo llegó cada pedazo. Todo por hilo: bin/compare corre
  # varios órdenes a la vez, mezclados, para que un rato lento de la API no castigue a uno solo.
  module Probe
    def post_streaming(body, on_head, languages: [])
      order = Thread.current[:order] or return super
      Thread.current[:fragments] = []
      system = body[:system].map { |block| block.merge(text: order.prompt_for(block[:text], Thread.current[:search])) }
      if order.message
        body = body.merge(messages: body[:messages].map { |m| m.merge(content: order.message_for(m[:content], Thread.current[:search])) })
      end
      output = body[:output_config].merge(format: { type: "json_schema", schema: order.schema })
      super(body.merge(system: system, output_config: output), on_head, languages: languages)
    end
  end

  module Clock
    def post(url, options = {}, &block)
      return Dry.stream(options, &block) if ENV["DRY_RUN"] == "1"

      fragments = Thread.current[:fragments]
      return super unless fragments && block

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      super(url, options) do |fragment|
        fragments << [ Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, fragment.to_s.dup ]
        block.call(fragment)
      end
    end
  end

  # DRY_RUN=1: una respuesta inventada con la forma y el orden del schema que se mandó, en pedazos como los de
  # la red. Prueba todo el camino (schema, tiempos, lectura a ciegas) sin llamar a la API
  module Dry
    Fragment = Struct.new(:to_s, :code)

    def self.stream(options)
      schema = JSON.parse(options[:body], symbolize_names: true).dig(:output_config, :format, :schema)
      data = sample(schema)
      data[:detected_case] = Thread.current[:dry_case] || "target_language"
      data[data[:detected_case] == "native_language" ? :meaning : :translation_options] = nil
      events = [ { type: "message_start", message: { model: "de-mentira", usage: { input_tokens: 100, output_tokens: 0 } } } ]
      events += data.to_json.scan(/.{1,40}/m).map { |text| { type: "content_block_delta", delta: { type: "text_delta", text: text } } }
      events << { type: "message_delta", delta: { stop_reason: "end_turn" }, usage: { output_tokens: 200 } }
      stream = events.map { |event| "event: #{event[:type]}\ndata: #{event.to_json}\n\n" }.join
      seconds = 0
      stream.b.scan(/.{1,97}/mn).each do |bytes|
        Thread.current[:fragments]&.push([ seconds += 0.01, bytes ])
        yield Fragment.new(bytes.force_encoding("UTF-8"), 200)
      end
      Fragment.new("", 200)
    end

    def self.sample(node)
      return sample(node[:anyOf].first) if node[:anyOf]
      return node[:enum].first if node[:enum]

      case node[:type]
      when "object" then node[:properties].transform_values { |v| sample(v) }
      when "array" then [ sample(node[:items]) ]
      when "integer" then 1
      else "texto «á» de \"prueba\", {así}"
      end
    end
  end

  # [Result, milestones] de una búsqueda con ese orden
  def self.lookup(name, **args)
    order = ALL.fetch(name) { raise ArgumentError, "No existe el orden #{name.inspect}. Hay: #{ALL.keys.join(', ')}" }
    Thread.current[:order] = order
    Thread.current[:search] = args
    result = AiDictionary.lookup(**args) { |_head| }
    [ result, milestones(order, arrivals(Thread.current[:fragments]), args) ]
  ensure
    Thread.current[:order] = Thread.current[:search] = Thread.current[:fragments] = nil
  end

  # de los fragmentos de la red (que cortan los eventos donde sea) al texto que había en cada momento
  def self.arrivals(fragments)
    pending = +"".b
    text = +""
    fragments.filter_map do |seconds, fragment|
      pending << fragment.b.gsub("\r\n", "\n")
      before = text.size
      while (cut = pending.index("\n\n"))
        line = pending.slice!(0, cut + 2).lines.find { |l| l.start_with?("data:") } or next
        payload = JSON.parse(line.delete_prefix("data:").force_encoding("UTF-8"))
        text << payload.dig("delta", "text").to_s if payload.dig("delta", "type") == "text_delta"
      end
      [ seconds, text.dup ] if text.size > before
    end
  end

  def self.install
    AiDictionary.singleton_class.prepend(Probe)
    HTTParty.singleton_class.prepend(Clock)
    Dir[File.join(__dir__, "orders", "*.rb")].sort.each { |file| require file }
  end
end
