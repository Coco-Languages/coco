# Experimento 3 (Michael, 25/12): de dónde sale el idioma equivocado (una palabra francesa definida en español).
# El mismo orden y los mismos campos que hoy; cambia una sola cosa en cada versión. Solo mira «¿qué quiere decir?».
# prompts/sin-ejemplos.txt es el SYSTEM_PROMPT del 25/12 (f80e916) sin ningún ejemplo en español ni en inglés.
module DefinitionLanguage
  PROMPTS = File.join(__dir__, "../prompts")
  ENGLISH = { "Español" => "Spanish", "Inglés" => "English", "Francés" => "French", "Portugués" => "Portuguese",
              "Italiano" => "Italian", "Alemán" => "German" }.freeze

  def self.read(name) = File.read(File.join(PROMPTS, "#{name}.txt"))
  def self.names(search) = search.values_at(:target_language, :native_language).map { |name| ENGLISH.fetch(name) }

  # las notas de francés de la app, que es lo que queda al quitar las de español e inglés
  def self.french_notes(prompt)
    notes = prompt[/^- French:.*/m] or raise ArgumentError, "El prompt ya no trae las notas de francés"
    "LANGUAGE NOTES (apply the ones for the target language):\n#{notes}"
  end
end

# ¿son los ejemplos en español e inglés?
Orders.define "sin-ejemplos",
  prompt: ->(text) { "#{DefinitionLanguage.read('sin-ejemplos')}\n#{DefinitionLanguage.french_notes(text)}" }

# ¿alcanza con nombrar el idioma de cada campo? Va en el mensaje y no en el prompt, para no partir la caché
Orders.define "idioma-nombrado",
  message: lambda { |search|
    target, native = DefinitionLanguage.names(search)
    "field_languages: short_gloss.disambiguator, every text in target_language_version and each example sentence are written in #{target}; " \
      "form_translation, short_gloss.translation, each example's translation and every text in native_language_version are written in #{native}."
  }

# ¿y si las instrucciones y los ejemplos son solo del idioma de la palabra?
Orders.define "solo-su-idioma",
  prompt: lambda { |_text, search|
    code = Language::OFFERED.key(search[:target_language])
    "#{DefinitionLanguage.read('sin-ejemplos')}\n#{DefinitionLanguage.read("idioma-#{code}")}"
  }
