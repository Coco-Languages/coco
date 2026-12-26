class Language < ApplicationRecord
  has_many :user_languages

  # Los idiomas que se pueden elegir al registrarse. Se crean al vuelo (find_or_create_by), así una
  # base nueva no necesita seeds.
  # El nombre de cada idioma en sí mismo, para elegirlo (la bienvenida)
  NATIVE_NAMES = { "es" => "Español", "en" => "English", "fr" => "Français" }.freeze

  OFFERED = { "es" => "Español", "en" => "Inglés", "fr" => "Francés", "pt" => "Portugués",
              "it" => "Italiano", "de" => "Alemán" }.freeze

  # El nombre en el idioma de la interfaz ("Spanish" / "Español"); `name` queda como respaldo.
  def display_name
    I18n.t(code, scope: :languages, default: name)
  end

  # Cada idioma en su propio idioma ("Español", "English"): en el selector de la definición, así
  # el botón ya avisa en qué idioma vas a leer (Michael, 2026-11-08). Uno sin entrada usa display_name.
  ENDONYMS = { "es" => "Español", "en" => "English", "fr" => "Français", "pt" => "Português",
               "it" => "Italiano", "de" => "Deutsch" }.freeze

  def endonym
    ENDONYMS[code] || display_name
  end

  # En inglés, para los prompts (están en inglés). Recibe `name` ("Francés"); uno sin entrada queda como está.
  ENGLISH_NAMES = { "es" => "Spanish", "en" => "English", "fr" => "French", "pt" => "Portuguese",
                    "it" => "Italian", "de" => "German" }.freeze

  def self.english_name(name)
    ENGLISH_NAMES.fetch(OFFERED.key(name), name)
  end

  def self.for_code!(code)
    find_by(code: code) || create!(code: code, name: OFFERED.fetch(code))
  end
end
