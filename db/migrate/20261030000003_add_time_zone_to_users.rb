class AddTimeZoneToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :time_zone, :string,
               comment: "Zona horaria IANA del navegador ('America/New_York'); nil = la de la app (Nueva York). " \
                        "El día de estudio empieza a las 4 am en ella (Fsrs::DAY_START_HOUR)"
  end
end
