# La página de inicio: buscar. Las pestañas son señal (mode_hint), no ruteo.
class SearchesController < ApplicationController
  # GET /?word=X&context=Y&mode=expression pre-llena el formulario (Atajo de iOS, links).
  # Con &go=1 además busca solo, sin tocar el botón. Desde Consumir llega &contenido=<id>&frase=<n> en vez
  # de &context=: la oración sale del contenido (de tu biblioteca y tu idioma), no viaja en la URL (revisión de
  # Michael a coco#90), y el contenido sigue en un campo oculto para guardar de dónde salió la búsqueda.
  def new
    load_home
    @from_content = library_content(params[:contenido])
    @context = @from_content&.sentence(params[:frase]) || params[:context]
  end

  # POST /buscar
  def create
    return redirect_to(root_path, alert: t(".blank")) if params[:word].blank?

    result = CaptureSearch.new(
      user_language: current_language, native_language: native_language,
      params: { word_or_phrase: params[:word].strip, context_sentence: params[:context].to_s.strip,
                mode_hint: params[:mode].presence || "meaning", content_id: library_content(params[:contenido])&.id }
    ).call
    redirect_to term_path(result.term, buscado: params[:word].strip, sin_oracion: (1 if params[:context].blank?), de_una: 1,
                                       respuesta: result.response&.id)
  rescue AiDictionary::Error => e
    Rails.logger.error("AiDictionary error: #{e.message}")
    Rails.error.report(e, handled: true)
    redirect_to root_path(word: params[:word], context: params[:context], mode: params[:mode]),
                alert: t(".failed")
  end
end
