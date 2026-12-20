namespace :preview do
  desc "En la vista previa de un PR (Coco.preview?): la cuenta y los datos de prueba de db/seeds.rb. Fuera de ella, nada"
  task seed: :environment do
    next unless Coco.preview?

    Rake::Task["db:seed"].invoke
  end
end
