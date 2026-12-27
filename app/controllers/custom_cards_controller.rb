# Carta propia (coco-hq/docs/carta-propia.md): traes algo de fuera y ya sabes cómo quieres la carta.
# Frente, dorso, pista y nota opcionales; si marcas "Que Coco la revise", CardReview la mira antes de
# guardarla y, si sugiere un cambio, eliges la tuya o la de Coco (ninguna va marcada: la carta es tuya).
# No pasa por el diccionario: no tiene entrada (captured_term nil).
class CustomCardsController < ApplicationController
  # GET /cartas/nueva (el botón "+" de abajo a la derecha)
  def new
    @card = {}
  end

  # POST /cartas/nueva. revisar=1: pasa por CardReview antes de guardar. elegida=tuya|coco: viene de
  # la pantalla de la sugerencia, se guarda tal cual (sin segunda revisión).
  def create
    @card = card_params
    # se pinta aquí mismo, sin redirigir: lo que escribiste nunca viaja en la URL
    if @card["front"].blank? || @card["back"].blank?
      flash.now[:alert] = t("cards.blank")
      return render(:new, status: :unprocessable_content)
    end

    review = submitted_review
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
    redirect_to new_custom_card_path, notice: t(notice_key(review), front: card.front, back: card.back)
  end

  private

  def card_params
    CardReview::FIELDS.to_h { |field| [ field, params[field].to_s.strip.presence ] }
  end

  # La revisión que trae la pantalla de la sugerencia. Solo es la historia de la carta: si llega rota,
  # la carta se guarda igual, sin ella.
  def submitted_review
    review = JSON.parse(params[:revision].to_s)
    review if review.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end

  # Nunca digas que Coco la revisó si la IA falló: la carta entró tal cual, sin revisar.
  def notice_key(review)
    return ".notice" unless review&.dig("ok")

    CardReview.failed?(review) ? ".notice_unreviewed" : ".notice_reviewed"
  end
end
