# POST /api/v1/reports: "Algo raro" desde el popover de la extensión (ver Report).
# params: captured_term_id, note (opcional). La extensión no estudia, así que no manda cartas.
class Api::V1::ReportsController < Api::BaseController
  before_action :authenticate_user!

  def create
    term = current_user.captured_terms.find_by(id: params[:captured_term_id])
    return render json: { error: "CapturedTerm no encontrado" }, status: :not_found if term.nil?

    report = Report.capture!(user: current_user, source: "extension", term: term, note: params[:note])
    render json: { report: { id: report.id } }
  end
end
