namespace :lemmas do
  desc "Siembra las formas → lema (lemmatization-lists) de los idiomas que todavía no las tienen"
  task import: :environment do
    LemmaList.import_pending
  end
end
