# Consumir (coco-hq docs/mvp.md, paso 1): pegas algo real y cada palabra se toca. Tocarla abre la
# búsqueda de siempre con esa palabra y su oración ya puestas (/?word=&contenido=<id>&frase=<n>&go=1: el
# inicio saca la oración del contenido, SearchesController#new; el Atajo de iOS sigue con &context=),
# así que no hay IA nueva aquí. Las que ya están en tu mazo salen marcadas (Content#deck_forms).
# Pegar crea el contenido y lo pone en tu biblioteca como input (UserContent).
class ContentsController < ApplicationController
  # GET /consumir: tu biblioteca, para agregar algo nuevo (?agregar=1 llega con el formulario abierto) y,
  # si te faltan, las lecturas de Coco
  def new
    @content = Content.new
    load_library
  end

  # POST /consumir (también "Leer este texto" desde una búsqueda, terms/_your_sentence). El mismo texto
  # otra vez abre el que ya tienes en tu biblioteca.
  def create
    return add_sample if params[:sample].present?

    if content_params[:body].present? && (same = library.find_by(body: content_params[:body]))
      return redirect_to content_path(same)
    end

    @content = Content.new(content_params.merge(language_id: current_language.language_id, added_by: current_user))
    @content.user_contents.build(user: current_user, kind: "input")
    if @content.save
      redirect_to content_path(@content)
    else
      load_library
      render :new, status: :unprocessable_entity
    end
  end

  # GET /consumir/:id
  def show
    @content = library.find(params[:id])
    @deck_forms = @content.deck_forms(current_user)
  end

  private

  # Una lectura de Coco («Descubre», ?sample=<clave>): el texto sale de config/sample_contents.yml, no del
  # formulario, y solo las del idioma que estudias. Ya agregada (por su clave), se reabre la tuya.
  def add_sample
    sample = SampleContent.for(current_language.language).find { |s| s.key == params[:sample] }
    return redirect_to new_content_path unless sample

    if (same = library.find_by(sample_key: sample.key))
      return redirect_to content_path(same)
    end

    content = Content.new(language_id: current_language.language_id, added_by: current_user, sample_key: sample.key,
                          title: sample.title, body: sample.body, source: sample.source)
    content.user_contents.build(user: current_user, kind: "input")
    content.save!
    redirect_to content_path(content)
  end

  # lo que consumes en tu biblioteca, en el idioma activo
  def library
    Content.inputs_of(current_user, current_language.language_id)
  end

  # las tarjetas no traen los textos enteros (Content.for_cards)
  def load_library
    @contents = library.for_cards.limit(60).to_a
    @samples = SampleContent.not_added_by(current_user, current_language.language)
  end

  def content_params
    params.require(:content).permit(:title, :body, :source)
  end
end
