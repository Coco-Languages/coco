# La página de inicio: buscar. Las pestañas son señal (mode_hint), no ruteo.
class SearchesController < ApplicationController
  # GET /?word=X&context=Y&mode=expression pre-llena el formulario (Atajo de iOS, links).
  # Con &go=1 además busca solo, sin tocar el botón. Desde Consumir llega &contenido=<id>&frase=<n> en vez
  # de &context=: la oración sale del contenido (de tu biblioteca y tu idioma), no viaja en la URL (revisión de
  # Michael a coco#90), y el contenido sigue en un campo oculto para guardar de dónde salió la búsqueda.
  def new
    # la búsqueda que arranca sola pinta solo el esqueleto del término (searches/_pending): sin el inicio,
    # sin sus consultas (Michael, revisión de coco#106)
    load_home unless auto_search?
    @from_content = library_content(params[:contenido])
    @context = @from_content&.sentence(params[:frase]) || params[:context]
  end

  # POST /buscar
  def create
    return redirect_to(root_path, alert: t(".blank")) if params[:word].blank?

    content = library_content(params[:contenido])
    result = CaptureSearch.new(
      user_language: current_language, native_language: native_language,
      params: { word_or_phrase: params[:word].strip, context_sentence: params[:context].to_s.strip,
                mode_hint: params[:mode].presence || "meaning", content_id: content&.id }
    ).call
    # contenido: de dónde salió ESTA búsqueda; la página del término lo pasa a la carta y a
    # "¿No es este sentido?" (revisión de Michael a coco#90 y #99)
    redirect_to term_path(result.term, buscado: params[:word].strip, sin_oracion: (1 if params[:context].blank?), de_una: 1,
                                       respuesta: result.response&.id, contenido: content&.id, frase: (params[:frase] if content))
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    # el formulario otra vez, con lo que escribiste y el contenido de donde venía, para reintentar; sin
    # redirigir, así la oración no queda en la URL ni en el historial (revisión de Michael a coco#90)
    load_home
    @from_content = content
    @context = params[:context]
    flash.now[:alert] = t(".failed")
    render :new, status: :unprocessable_content
  end

  # POST /buscar/tiempo (respuesta, primera, completa en segundos): lo que tardó en verse en pantalla,
  # medido por search_controller.js (AiResponse#record_client_timing)
  def timing
    AiResponse.find_by(id: params[:respuesta], user_id: current_user.id)
              &.record_client_timing(first_useful: params[:primera], complete: params[:completa], surface: "web")
    head :no_content
  end
end
