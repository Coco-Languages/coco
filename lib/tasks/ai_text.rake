namespace :ai_text do
  # Arregla lo ya guardado con escapes dobles o acentos rotos del modelo (ver AiText). Sin APPLY=1 solo cuenta.
  #   bin/rails ai_text:repair            # qué filas cambiarían
  #   APPLY=1 bin/rails ai_text:repair    # las arregla
  desc "Arregla textos guardados con escapes dobles o acentos rotos del modelo (\\u00f3, \\\", barra final)"
  task repair: :environment do
    apply = ENV["APPLY"] == "1"
    models = [ AiResponse, Sense, SenseTranslation, SenseExample, CapturedTerm, Flashcard, Report ]
    models.each do |model|
      columns = model.columns.select { |c| %i[string text jsonb].include?(c.type) }.map(&:name)
      fixed = 0
      model.find_each do |record|
        changes = columns.filter_map do |column|
          value = record[column]
          [ column, AiText.repair(value) ] if AiText.garbled?(value)
        end.to_h
        next if changes.empty?

        fixed += 1
        puts "#{model.name} ##{record.id}: #{changes.keys.join(', ')}"
        record.update_columns(changes) if apply
      end
      puts "#{model.name}: #{fixed} #{apply ? 'arregladas' : 'por arreglar'}"
    end
  end
end
