namespace :db do
  desc "Crea o actualiza el rol coco_readonly (POST /admin/sql) si hay READONLY_SQL_TOKEN; si no, nada"
  task readonly_role: :environment do
    if ReadonlySql.token
      ReadonlySql.setup_role!
      puts "[sql-ro] rol #{ReadonlySql::ROLE} listo"
    end
  end
end
