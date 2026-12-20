namespace :lemmas do
  desc "Siembra las formas → lema (lemmatization-lists) de los idiomas que todavía no las tienen"
  task import: :environment do
    # la vista previa de un PR no carga las listas (minutos y cientos de MB por vista previa): sin
    # ellas, el lema lo pone la respuesta (enlatada, ahí)
    next puts("[lemmas] vista previa: sin listas de formas") if Coco.preview?

    LemmaList.import_pending
  end
end
