# Consultas de solo lectura a la base, para que Claude confirme bugs de datos sin pedirle a Michael
# que corra cada consulta (POST /admin/sql, bin/prod-sql; ver coco-hq/docs/prod-solo-lectura.md).
#
# Corre con su propio rol de Postgres (`coco_readonly`), no con el de la app: aunque una consulta
# intente escaparse (varias sentencias, set_config('role', ...)), ese rol solo tiene SELECT. Además
# cada consulta va en una transacción READ ONLY con un tope de tiempo y de filas.
#
# El rol tiene la misma contraseña que el token de la API (READONLY_SQL_TOKEN): la base no tiene
# puerto público, así que la contraseña sola no sirve desde fuera. `bin/rails db:readonly_role` (en
# cada arranque, tras db:prepare) crea el rol y rehace los permisos, así que las tablas nuevas entran
# solas. Lo que nunca ve: las columnas de HIDDEN_COLUMNS (`SELECT *` en esas tablas falla; nombra
# las columnas). Una columna sensible nueva (correos, contraseñas, tokens) va aquí.
class ReadonlySql
  ROLE = "coco_readonly".freeze
  HIDDEN_COLUMNS = { "users" => %w[email password_digest], "invitations" => %w[token] }.freeze
  MAX_ROWS = 500
  TIMEOUT = "10s".freeze

  class Record < ActiveRecord::Base
    self.abstract_class = true
  end

  def self.token = ENV["READONLY_SQL_TOKEN"].presence

  # Crea o actualiza el rol y sus permisos. Corre con la conexión de la app (dueña de las tablas).
  def self.setup_role!(password = token)
    raise ArgumentError, "falta READONLY_SQL_TOKEN" if password.blank?

    conn = ActiveRecord::Base.connection
    exists = conn.select_value("SELECT 1 FROM pg_roles WHERE rolname = #{conn.quote(ROLE)}")
    conn.execute("#{exists ? 'ALTER' : 'CREATE'} ROLE #{ROLE} LOGIN PASSWORD #{conn.quote(password)}")
    conn.execute("ALTER ROLE #{ROLE} SET default_transaction_read_only = on")
    conn.execute("ALTER ROLE #{ROLE} SET statement_timeout = '#{TIMEOUT}'")
    conn.execute("GRANT CONNECT ON DATABASE #{conn.quote_table_name(conn.current_database)} TO #{ROLE}")
    conn.execute("GRANT USAGE ON SCHEMA public TO #{ROLE}")
    conn.execute("REVOKE ALL ON ALL TABLES IN SCHEMA public FROM #{ROLE}")
    conn.tables.each do |table|
      hidden = HIDDEN_COLUMNS.fetch(table, [])
      if hidden.empty?
        conn.execute("GRANT SELECT ON #{conn.quote_table_name(table)} TO #{ROLE}")
      else
        columns = conn.columns(table).map(&:name) - hidden
        conn.execute("GRANT SELECT (#{columns.map { |c| conn.quote_column_name(c) }.join(', ')}) ON #{conn.quote_table_name(table)} TO #{ROLE}")
      end
    end
  end

  # => { columns: [...], rows: [[...]], row_count:, truncated: }. Un error de SQL sube como
  # ActiveRecord::StatementInvalid.
  def self.query(sql)
    connect!
    Record.connection_pool.with_connection do |conn|
      conn.transaction do
        raise "ReadonlySql no corre como #{ROLE}" unless conn.select_value("SELECT current_user") == ROLE

        conn.execute("SET TRANSACTION READ ONLY")
        conn.execute("SET LOCAL statement_timeout = '#{TIMEOUT}'")
        result = conn.select_all(sql.to_s.strip.delete_suffix(";"))
        rows = result.rows
        { columns: result.columns, rows: rows.first(MAX_ROWS), row_count: rows.size, truncated: rows.size > MAX_ROWS }
      end
    end
  end

  def self.connect!
    # Una vez por proceso (cambiar el token = redeploy). Sin esto, Record usaría la conexión de la
    # app y su rol, que escribe; query lo comprueba igual con current_user.
    @connected ||= begin
      config = ActiveRecord::Base.connection_db_config.configuration_hash
      Record.establish_connection(config.merge(username: ROLE, password: token, max_connections: 2))
      true
    end
  end
end
