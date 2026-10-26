# La lista de cosas por aprender y el detalle de cada entrada.
class TermsController < ApplicationController
  before_action :set_term, except: :index

  # GET /lista: la banda más frecuente primero (los huecos más básicos del mapa). Top 5 destacado.
  def index
    @terms = current_language.captured_terms.prioritized_list.map { |term| TermSummary.for(term, current_language) }
  end

  # GET /terminos/:id: también es donde aterriza una búsqueda (?buscado=lo que se escribió).
  def show
    @summary = TermSummary.for(@term, current_language)
    @response = @term.ai_responses.select { |r| r.question.nil? }.min_by(&:created_at)&.response_json
    @sense = Sense.summary_for(@term, current_user)
  end

  # PATCH /terminos/:id/lista: la captura completa pasa a la lista, sin más decisiones.
  def add_to_list
    @term.add_to_list!
    redirect_to term_path(@term), notice: "En tu lista."
  end

  # PATCH /terminos/:id/descartar
  def discard
    @term.update!(state: :discarded)
    redirect_to terms_path
  end

  # PATCH /terminos/:id/otro-sentido: "¿No es este sentido?" (ver SenseRejection)
  def other_sense
    result = SenseRejection.call(term: @term, user_language: current_language, native_language: native_language)
    return redirect_to(term_path(@term)) if result.nil?

    searched = result.term.ai_responses.max_by(&:created_at)&.meta.to_h["searched_term"]
    redirect_to term_path(result.term, buscado: searched.presence || result.term.term)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    redirect_to term_path(@term), alert: "La búsqueda falló. Intenta de nuevo."
  end

  private

  def set_term
    @term = current_language.captured_terms.includes(:ai_responses).find(params[:id])
  end
end
