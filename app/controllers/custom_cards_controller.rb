# Carta propia (coco-hq/docs/carta-propia.md): traes algo de fuera y ya sabes cómo quieres la carta.
# Frente, dorso, pista y nota opcionales; si marcas "Que Coco la revise", CardReview la mira antes de
# guardarla y, si sugiere un cambio, eliges la tuya o la de Coco (ninguna va marcada: la carta es tuya).
# No pasa por el diccionario: no tiene entrada (captured_term nil).
#
# GET /cartas/nueva acepta ?frente=&dorso=&pista=&nota= para prellenarla: es la puerta de "hacer carta
# de esto" desde leer, preguntar o escribir.
class CustomCardsController < ApplicationController
  PREFILL = { "front" => :frente, "back" => :dorso, "hint" => :pista, "note" => :nota }.freeze

  # GET /cartas/nueva (el botón "+" de abajo a la derecha)
  def new
    @card = PREFILL.to_h { |field, param| [ field, params[param].to_s ] }
  end

  # POST /cartas/nueva. revisar=1: pasa por CardReview antes de guardar. elegida=tuya|coco: viene de
  # la pantalla de la sugerencia, se guarda tal cual (sin segunda revisión).
  def create
    @card = card_params
    return redirect_to(new_custom_card_path(PREFILL.to_h { |field, param| [ param, @card[field] ] }), alert: t("cards.blank")) if @card["front"].blank? || @card["back"].blank?

    review = params[:revision].present? ? JSON.parse(params[:revision]) : nil
    if params[:revisar] == "1"
      @result = CardReview.review(@card, target_language: current_language.language, native_language: native_language)
      return render(:review, status: :unprocessable_content) unless @result["ok"]

      review = { "ok" => true, "meta" => @result["meta"], "draft" => @card.compact }
    end
    review = review.merge("chosen" => params[:elegida]) if review && params[:elegida].in?(%w[tuya coco])

    extra = { "hint" => @card["hint"], "note" => @card["note"] }.compact
    extra["review"] = CardReview.history(review, @card)
    card = current_language.flashcards.create!(card_type: :custom, front: @card["front"], back: @card["back"], extra: extra)
    flash[:study_link] = true
    notice = review&.dig("ok") ? t(".notice_reviewed", front: card.front, back: card.back) : t(".notice", front: card.front, back: card.back)
    redirect_to new_custom_card_path, notice: notice
  end

  private

  def card_params
    CardReview::FIELDS.to_h { |field| [ field, params[field].to_s.strip.presence ] }
  end
end
