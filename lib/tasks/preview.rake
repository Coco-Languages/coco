namespace :preview do
  desc "Antes de db:prepare: en una vista previa, corta el arranque si la base no está vacía ni es suya (PreviewDatabase)"
  task check_database: :environment do
    PreviewDatabase.check!
  end

  desc "Después de db:prepare: marca la base con el nombre del entorno de Railway (PreviewDatabase)"
  task mark_database: :environment do
    PreviewDatabase.mark!
  end

  desc "En la vista previa de un PR (Coco.preview?): la cuenta y los datos de prueba de db/seeds.rb. Fuera de ella, nada"
  task seed: :environment do
    next unless Coco.preview?

    Rake::Task["db:seed"].invoke
  end
end
