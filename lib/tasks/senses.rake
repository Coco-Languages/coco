# Publicar correcciones ya revisadas de acepciones, y deshacerlas (SenseCorrection; el porqué, en
# coco-hq/docs/definiciones-vivas.md). Sin APPLY=1 solo muestra antes / después y no escribe.
#
#   bin/rails senses:correct FILE=db/corrections/2026-12-25.yml [ONLY=95,121] [APPLY=1]
#   bin/rails senses:undo REVISION=3 REASON="..." [APPLY=1]
#
# El archivo, una lista de: sense, lemma, digest (el texto que se revisó), reason, data, translations
# ({ código del nativo: ... }) y, si hace falta, encounters ({ id de la búsqueda: { campo: texto } }).
namespace :senses do
  show = lambda do |changes|
    flat = ->(value, path = []) { value.is_a?(Hash) ? value.flat_map { |k, v| flat.(v, path + [ k ]) } : [ [ path.join("."), value.is_a?(Array) ? value.map { |v| v.is_a?(Hash) ? v["sentence"] : v } : value ] ] }
    before, after = %w[before after].map { |side| flat.(changes[side]).to_h }
    (before.keys | after.keys).each do |field|
      puts "  #{field}\n    - #{before[field].inspect}\n    + #{after[field].inspect}" if before[field] != after[field]
    end
    changes["entries"].each { |entry| puts "  entrada #{entry['id']}: #{entry['before'].inspect} → #{entry['after'].inspect}" }
    changes["cards"].each { |card| puts "  carta #{card['id']}: #{card['before'].inspect} → #{card['after'].inspect}" }
    changes["encounters"].each do |change|
      puts "  búsqueda #{change['id']} · #{change['sentence'].inspect}"
      change["fields"].each { |field, (before, after)| puts "    #{field}\n      - #{before.inspect}\n      + #{after.inspect}" }
    end
    puts "  OJO, otras búsquedas de esa oración dicen lo mismo y no están en la lista: #{changes['copies'].join(', ')}" if changes["copies"].any?
    puts "  cartas que no se tocan (editadas): #{changes['edited'].join(', ')}" if changes["edited"].any?
  end

  desc "Publica las correcciones de FILE (sin APPLY=1 solo las muestra)"
  task correct: :environment do
    apply = ENV["APPLY"] == "1"
    rows = YAML.safe_load_file(ENV.fetch("FILE"))
    rows = rows.select { |row| ENV["ONLY"].split(",").map(&:to_i).include?(row["sense"]) } if ENV["ONLY"]
    # todas o ninguna: si una no se puede publicar, no se publica ninguna
    ActiveRecord::Base.transaction do
      rows.each do |row|
        translations = row["translations"].transform_keys { |code| Language.find_by!(code: code).id }
        correction = SenseCorrection.new(sense: Sense.find(row["sense"]), data: row["data"], translations: translations,
                                         encounters: row["encounters"].to_h, **row.slice("lemma", "digest", "reason").symbolize_keys)
        puts "Acepción #{row['sense']} · #{row['lemma']} · #{row['reason']}"
        show.(correction.plan)
        puts "  PUBLICADA: revisión #{correction.publish!.id}" if apply
      rescue SenseCorrection::Refused => e
        abort "  NO SE PUBLICA NADA: #{e.message}" if apply
        puts "  NO SE PUEDE: #{e.message}"
      end
    end
    puts "Nada escrito. Con APPLY=1 se publica." unless apply
  end

  desc "Deshace la corrección REVISION (sin APPLY=1 solo muestra a qué vuelve)"
  task undo: :environment do
    revision = SenseRevision.find(ENV.fetch("REVISION"))
    puts "Deshacer la revisión #{revision.id} · acepción #{revision.sense_id} · #{revision.sense.lemma_text}"
    show.(SenseCorrection.plan_undo(revision))
    next puts("Nada escrito. Con APPLY=1 se deshace.") unless ENV["APPLY"] == "1"

    puts "DESHECHA: revisión #{SenseCorrection.undo!(revision, reason: ENV.fetch('REASON')).id}"
  rescue SenseCorrection::Refused => e
    abort "NO SE PUEDE: #{e.message}"
  end
end
