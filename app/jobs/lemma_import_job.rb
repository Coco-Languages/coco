# Siembra la lista de formas → lema de un idioma recién creado (ver LemmaList). En segundo plano:
# el registro no espera la descarga.
class LemmaImportJob < ApplicationJob
  def perform(language_id)
    language = Language.find_by(id: language_id)
    return if language.nil? || language.lemmas_imported_at || !LemmaList::CODES.include?(language.code)

    LemmaList.import!(language)
  rescue StandardError => e
    # sin lista la búsqueda funciona igual (la IA dice el lema); el arranque la reintenta
    Rails.logger.warn("LemmaImportJob(#{language_id}) falló: #{e.class}: #{e.message}")
  end
end
