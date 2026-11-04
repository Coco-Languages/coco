# POST /admin/sql (sql=...): una consulta de solo lectura en producción, para los hilos de Claude
# (bin/prod-sql). Auth: `Authorization: Bearer <READONLY_SQL_TOKEN>`; sin esa variable, o con otro
# token, 404. Cómo y por qué: ReadonlySql y coco-hq/docs/prod-solo-lectura.md.
class Admin::SqlController < ActionController::API
  def create
    token = ReadonlySql.token
    given = request.headers["Authorization"].to_s.delete_prefix("Bearer ")
    unless token && ActiveSupport::SecurityUtils.secure_compare(given, token)
      return render json: { error: "Not Found" }, status: :not_found
    end

    Rails.logger.info("[sql-ro] #{params[:sql].to_s.squish.truncate(1000)}")
    render json: ReadonlySql.query(params[:sql])
  rescue ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
