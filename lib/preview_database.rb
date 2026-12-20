# Que la vista previa de un PR nunca escriba en una base que no es suya (sobre todo, la de producción).
#
# En Railway cada vista previa debería tener su propio Postgres (DATABASE_URL como referencia,
# ${{Postgres.DATABASE_URL}}). Si DATABASE_URL apuntara a producción (pegada a mano en vez de
# referencia, por ejemplo), db:prepare migraría y sembraría ahí. Por eso el entrypoint corre
# `preview:check_database` ANTES de db:prepare, en el mismo proceso: en una vista previa, solo sigue si
# la base está vacía (recién creada) o si ya lleva la marca de ESTA vista previa; si no, corta el
# arranque antes de cualquier escritura. Después de db:prepare, `preview:mark_database` deja la marca
# (ar_internal_metadata.railway_environment) en todos los entornos, producción incluida.
# En los logs, `[db]` dice a qué base se conectó cada entorno, con datos que no son secretos: el
# nombre del entorno, el de la base y el identificador del clúster de Postgres (único por servidor).
module PreviewDatabase
  KEY = "railway_environment".freeze

  class NotThisPreviews < StandardError; end

  def self.environment = ENV["RAILWAY_ENVIRONMENT_NAME"].presence || (Coco.preview? ? "local-preview" : nil)

  def self.check!
    log_identity
    return unless Coco.preview?

    tables = connection.tables
    return puts("[db] base vacía: es de esta vista previa") if tables.empty?

    mark = tables.include?("ar_internal_metadata") ? connection.select_value(
      "SELECT value FROM ar_internal_metadata WHERE key = #{connection.quote(KEY)}"
    ) : nil
    return puts("[db] la base ya es de esta vista previa (#{mark})") if mark == environment

    raise NotThisPreviews, "[db] la base no es de esta vista previa (tiene tablas y su marca es " \
                           "#{mark.inspect}, no #{environment.inspect}): no se arranca, para no escribir en ella"
  rescue ActiveRecord::NoDatabaseError
    puts "[db] la base todavía no existe: db:prepare la crea para esta vista previa"
  end

  def self.mark!
    return if environment.nil?

    ActiveRecord::Base.connection_pool.internal_metadata[KEY] = environment
  end

  def self.log_identity
    cluster = begin
      connection.select_value("SELECT system_identifier FROM pg_control_system()")
    rescue ActiveRecord::StatementInvalid
      "?"
    end
    puts "[db] entorno=#{environment || Rails.env} base=#{connection.current_database} clúster=#{cluster}"
  rescue ActiveRecord::NoDatabaseError
    nil
  end

  def self.connection = ActiveRecord::Base.connection
  private_class_method :connection, :log_identity
end
