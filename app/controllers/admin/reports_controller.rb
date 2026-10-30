# PATCH /admin/reportes/:id/revisado: un reporte ya revisado sale de la lista de pendientes.
class Admin::ReportsController < Admin::SearchesController
  def resolve
    Report.find(params[:id]).update!(resolved_at: Time.current)
    redirect_to admin_searches_path
  end
end
