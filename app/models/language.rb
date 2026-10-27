class Language < ApplicationRecord
  has_many :user_languages

  # la lista de formas → lema del idioma (LemmaList), en segundo plano
  after_create_commit { LemmaImportJob.perform_later(id) }

  # Los idiomas que se pueden elegir al registrarse. Se crean al vuelo (find_or_create_by), así una
  # base nueva no necesita seeds.
  OFFERED = { "es" => "Español", "en" => "Inglés", "fr" => "Francés", "pt" => "Portugués",
              "it" => "Italiano", "de" => "Alemán" }.freeze

  # El nombre en el idioma de la interfaz ("Spanish" / "Español"); `name` queda como respaldo.
  def display_name
    I18n.t(code, scope: :languages, default: name)
  end

  def self.for_code!(code)
    find_by(code: code) || create!(code: code, name: OFFERED.fetch(code))
  end
end
