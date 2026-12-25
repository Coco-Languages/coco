namespace :ai_text do
  # Arregla lo ya guardado con escapes dobles o acentos rotos del modelo (ver AiText). Solo toca los campos de FIELDS:
  # texto que escribió la IA. Lo que escribe el usuario (oraciones, notas, cartas, que se pueden editar), los reportes
  # (la prueba de lo que vio) y las definiciones compartidas (copias congeladas) no se tocan nunca.
  #   bin/rails ai_text:repair            # muestra antes → después de cada texto; no escribe
  #   APPLY=1 bin/rails ai_text:repair    # lo mismo, y lo guarda
  desc "Arregla textos de la IA guardados con escapes dobles o acentos rotos (sin APPLY=1 solo muestra antes → después)"
  task repair: :environment do
    apply = ENV["APPLY"] == "1"
    # modelo => [ columnas, idiomas de esos textos ]
    fields = {
      AiResponse => [ %w[response_json], ->(r) { [ r.language, r.native_language ] } ],
      Sense => [ %w[data], ->(s) { [ s.language ] } ],
      SenseTranslation => [ %w[data], ->(t) { [ t.sense.language, t.native_language ] } ],
      SenseExample => [ %w[contextual_meaning contextual_meaning_native], ->(e) { [ e.sense.language, e.native_language ] } ]
    }
    # dentro del JSON: lo que se seleccionó en la página, copiado tal cual
    source_text = %w[analyzed_unit]

    leaves = lambda do |value, path = []|
      case value
      when Hash then value.flat_map { |key, item| source_text.include?(key) ? [] : leaves.(item, path + [ key ]) }
      when Array then value.each_with_index.flat_map { |item, i| leaves.(item, path + [ i ]) }
      when String then [ [ path, value ] ]
      else []
      end
    end

    fields.each do |model, (columns, languages_of)|
      fixed = pending = 0
      model.find_each do |record|
        languages = languages_of.(record).compact.map(&:name)
        changes = columns.each_with_object({}) do |column, all|
          value = record[column].deep_dup
          leaves.(value).each do |path, text|
            next unless AiText.garbled?(text)

            repaired = AiText.repair(text, languages: languages)
            where = "#{model.name} ##{record.id} #{[ column, *path ].join('.')}"
            if AiText.garbled?(repaired)
              pending += 1
              puts "#{where}\n  QUEDA ROTO: #{repaired}"
            end
            next if repaired == text

            puts "#{where}\n  antes:   #{text}\n  después: #{repaired}"
            if path.empty? then value = repaired
            else path[0...-1].reduce(value) { |parent, key| parent[key] }[path.last] = repaired
            end
            all[column] = value
          end
        end
        next if changes.empty?

        fixed += 1
        record.update_columns(changes) if apply
      end
      puts "#{model.name}: #{fixed} filas #{apply ? 'arregladas' : 'por arreglar'}, #{pending} textos que quedan rotos"
    end
  end
end
