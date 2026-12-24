# Errores de producción → Sentry. Sin SENTRY_DSN (dev, test, CI) no se inicializa y no manda nada.
# Captura sola las excepciones no rescatadas (web, API, jobs) y todo lo que pase por
# Rails.error.report: ahí van los errores que rescatamos para que el usuario siga (la IA que
# falla, el selector, el traductor, el dedupe), que si no solo quedarían en el log.
if ENV["SENTRY_DSN"].present?
  Sentry.init do |config|
    config.dsn = ENV["SENTRY_DSN"]
    config.environment = ENV.fetch("SENTRY_ENVIRONMENT") { Coco.preview? ? "preview" : Rails.env }
    config.release = ENV["RAILWAY_GIT_COMMIT_SHA"] # Railway lo pone en cada deploy
    # Lo que mandamos con Rails.error.report (errores rescatados) también va a Sentry.
    config.rails.register_error_subscriber = true
    config.breadcrumbs_logger = [ :active_support_logger, :http_logger ]
    # Sin datos personales (IP, cookies, emails): el contexto es el id de usuario, nada más.
    config.send_default_pii = false
    # La URL de la petición, sin la llave de una definición compartida (share_link_logs.rb).
    config.before_send = lambda do |event, _hint|
      event.request.url = ShareLinkLogs.hide(event.request.url) if event.request
      event
    end
    # Solo errores, sin trazas de rendimiento (para no gastar la cuota gratis).
    config.traces_sample_rate = 0.0
    # Errores que no son nuestros: un cliente que corta el stream.
    config.excluded_exceptions += [ "ActionController::Live::ClientDisconnected" ]
  end
end
