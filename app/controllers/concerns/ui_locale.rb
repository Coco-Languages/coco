# Los idiomas de la interfaz (config.i18n.available_locales) y cómo leerlos de una petición.
# La web lo usa junto con el idioma nativo (ApplicationController#switch_locale); la API, solo con
# Accept-Language, que la extensión manda con el idioma de Chrome.
module UiLocale
  private

  def browser_locale
    request.headers["Accept-Language"].to_s.scan(/\b([a-z]{2})(?:-[A-Za-z]+)?\b/).flatten
           .lazy.filter_map { |code| supported_locale(code) }.first
  end

  def supported_locale(code)
    code.to_s.to_sym.presence_in(I18n.available_locales)
  end
end
