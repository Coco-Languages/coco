# POST /api/v1/reports: "Algo raro" desde el popover de la extensión (ver Report).
# params: captured_term_id, note (opcional), response_id (opcional: la respuesta que se ve; sin él, de una
# extensión vieja, la última). La extensión no estudia, así que no manda cartas.
class Api::V1::ReportsController < Api::BaseController
  before_action :authenticate_user!

  def create
    term = current_user.captured_terms.find_surviving(params[:captured_term_id])
    return render json: { error: "CapturedTerm no encontrado" }, status: :not_found if term.nil?

    response = params[:response_id].present? ? term.search_response(params[:response_id]) : term.searches.last
    report = Report.capture!(user: current_user, source: "extension", term: term, note: params[:note], response: response)
    render json: { report: { id: report.id } }
  end
end
