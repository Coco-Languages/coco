# Leer (coco-hq docs/mvp.md, paso 1): pegas algo real y cada palabra se toca. Tocarla abre la búsqueda
# de siempre con esa palabra y su oración ya puestas (/?word=&context=&go=1, el mismo camino del Atajo
# de iOS), así que no hay IA nueva aquí. Las que ya están en tu mazo salen marcadas (UserText#deck_forms).
class TextsController < ApplicationController
  # GET /leer: pegar un texto, y los últimos que pegaste
  def new
    @text = UserText.new
    @texts = texts.recent.limit(20)
  end

  # POST /leer
  def create
    @text = texts.new(text_params)
    if @text.save
      redirect_to text_path(@text)
    else
      @texts = texts.recent.limit(20)
      render :new, status: :unprocessable_entity
    end
  end

  # GET /leer/:id
  def show
    @text = texts.find(params[:id])
    @deck_forms = @text.deck_forms
  end

  private

  # los textos del usuario en su idioma activo
  def texts
    UserText.where(user: current_user, language_id: current_language.language_id, kind: "read")
  end

  def text_params
    params.require(:text).permit(:title, :body, :source)
  end
end
