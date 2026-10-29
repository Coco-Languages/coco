# Siembra las formas → lema de un idioma con lemmatization-lists de Michal Měchura
# (https://github.com/michmech/lemmatization-lists, licencia ODbL: atribución; compartir igual
# solo si se publica la base derivada). Español ~500k formas, inglés ~42k. Lo que la lista no
# trae (clíticos como "dámelo", jerga) lo completa la IA (Inflection.learn!).
#
# Se corre sola al arrancar en producción (bin/docker-entrypoint › lemmas:import, en otro proceso)
# para todos los idiomas que se ofrecen al registrarse (Language::OFFERED), aunque nadie los use
# todavía: así quien se registra ya los encuentra cargados. No dentro de Puma: el español pesa ~100 MB y ~100 s. A mano: bin/rails lemmas:import.
# Re-correrla no duplica nada.
class LemmaList
  URL = "https://raw.githubusercontent.com/michmech/lemmatization-lists/master/lemmatization-%s.txt".freeze
  CODES = %w[ast bg ca cs cy de en es et fa fr ga gd gl gv hu it pt ro sk sl sv uk].freeze
  BATCH = 5_000

  def self.import_pending
    Language::OFFERED.each_key { |code| Language.for_code!(code) }
    Language.where(lemmas_imported_at: nil, code: CODES).find_each { |language| import!(language) }
  end

  # text: el archivo (lemma\tforma por línea); por defecto se descarga. Devuelve cuántas formas leyó.
  def self.import!(language, text = download(language.code))
    now = Time.current
    # dos pasadas sobre el texto, sin juntar las ~500k filas en memoria: primero los lemas, después las formas
    lemma_texts = {}
    each_pair(text) { |lemma, _form| lemma_texts[lemma.downcase] ||= lemma }
    lemma_texts.each_slice(BATCH) do |slice|
      Lemma.insert_all(slice.map { |key, lemma| { language_id: language.id, text: lemma, key: key, created_at: now, updated_at: now } },
                       unique_by: %i[language_id key])
    end

    ids = Lemma.where(language_id: language.id).pluck(:key, :id).to_h
    rows = []
    count = 0
    flush = lambda do
      Inflection.insert_all(rows, unique_by: %i[language_id form lemma_id]) if rows.any?
      rows = []
    end
    each_pair(text) do |lemma, form|
      count += 1
      rows << { language_id: language.id, form: form, lemma_id: ids.fetch(lemma.downcase), source: "list", created_at: now, updated_at: now }
      flush.call if rows.size >= BATCH
    end
    flush.call

    language.update!(lemmas_imported_at: now)
    Rails.logger.info("LemmaList: #{count} formas, #{lemma_texts.size} lemas para #{language.code}")
    count
  end

  # Cada línea es "lema\tforma" (CRLF, BOM en la primera). Solo trae las formas distintas de su
  # lema; las que vienen iguales se saltan igual.
  def self.each_pair(text)
    text.each_line do |line|
      lemma, form = line.delete_prefix("﻿").chomp.split("\t", 2).map { |part| part.to_s.strip }
      next if lemma.blank? || form.blank?

      form = form.downcase
      yield lemma, form unless form == lemma.downcase
    end
  end

  def self.download(code)
    response = HTTParty.get(format(URL, code), timeout: 120)
    raise "LemmaList: #{code} respondió #{response.code}" unless response.code == 200

    response.body.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  private_class_method :each_pair, :download
end
