# POST /reportes: "Algo raro" en la página de un término o en una carta del estudio (ver Report).
# Responde dentro del turbo-frame del formulario: un "Gracias" en su lugar.
class ReportsController < ApplicationController
  def create
    if params[:note].blank? # el navegador ya lo pide (required + trim_controller); esto es por si no
      return render partial: "reports/form", status: :unprocessable_content,
                    locals: { term_id: params[:term_id], response_id: params[:response_id], card_id: params[:card_id], open: true }
    end

    if params[:card_id].present?
      card = current_user.flashcards.find(params[:card_id])
      Report.capture!(user: current_user, source: "card", card: card, note: params[:note])
    else
      term = current_user.captured_terms.find_surviving(params[:term_id]) or raise ActiveRecord::RecordNotFound
      Report.capture!(user: current_user, source: "term", term: term, note: params[:note], response_id: params[:response_id])
    end
    render partial: "reports/thanks"
  end
end
