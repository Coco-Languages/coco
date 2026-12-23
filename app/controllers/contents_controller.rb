# Consumir (coco-hq docs/mvp.md, paso 1): pegas algo real y cada palabra se toca. Tocarla abre la
# búsqueda de siempre con esa palabra y su oración ya puestas (/?word=&contenido=<id>&frase=<n>&go=1: el
# inicio saca la oración del contenido, SearchesController#new; el Atajo de iOS sigue con &context=),
# así que no hay IA nueva aquí. Las que ya están en tu mazo salen marcadas (Content#deck_forms).
# Pegar crea el contenido y lo pone en tu biblioteca como input (UserContent).
class ContentsController < ApplicationController
  # GET /consumir: pegar un texto, y los últimos que agregaste
  def new
    @content = Content.new
    @contents = recent_contents
  end

  # POST /consumir (también "Leer este texto" desde una búsqueda, terms/_your_sentence). El mismo texto
  # otra vez abre el que ya tienes en tu biblioteca.
  def create
    if content_params[:body].present? && (same = library.find_by(body: content_params[:body]))
      return redirect_to content_path(same)
    end

    @content = Content.new(content_params.merge(language_id: current_language.language_id, added_by: current_user))
    @content.user_contents.build(user: current_user, kind: "input")
    if @content.save
      redirect_to content_path(@content)
    else
      @contents = recent_contents
      render :new, status: :unprocessable_entity
    end
  end

  # GET /consumir/:id
  def show
    @content = library.find(params[:id])
    @deck_forms = @content.deck_forms(current_user)
  end

  private

  # lo que consumes en tu biblioteca, en el idioma activo
  def library
    current_user.contents.where(language_id: current_language.language_id, user_contents: { kind: "input" })
  end

  # la lista de los últimos solo muestra título y cuándo lo agregaste: sin traer los textos enteros
  def recent_contents
    library.reorder("user_contents.created_at DESC").select(:id, :title, "user_contents.created_at AS added_at").limit(20)
  end

  def content_params
    params.require(:content).permit(:title, :body, :source)
  end
end
