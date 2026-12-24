# El link de una definición compartida lleva su llave en la ruta (/d/:token), y Rails solo esconde los
# parámetros: el log decía `Started GET "/d/<token>"` y `Redirected to .../d/<token>`. Aquí se esconde
# en los dos, y en la URL que Sentry adjunta a un error (config/initializers/sentry.rb).
# Lo que no se puede tocar es el registro HTTP de Railway, que guarda la ruta 30 días y solo lo ve quien
# tiene acceso al proyecto.
module ShareLinkLogs
  TOKEN_IN_PATH = %r{(?<=/d/)[^/?#\s]+}

  def self.hide(text)
    text&.sub(TOKEN_IN_PATH, "[FILTERED]")
  end

  # "Started GET ...", y el `path` de los eventos de Rails
  module Path
    def filtered_path = ShareLinkLogs.hide(super)
  end

  # "Redirected to ..."
  module Location
    def filtered_location = ShareLinkLogs.hide(super)
  end
end

ActionDispatch::Request.prepend(ShareLinkLogs::Path)
ActionDispatch::Response.prepend(ShareLinkLogs::Location)
