# POST /api/v1/client_errors: la extensión manda aquí sus errores de JavaScript y el servidor los
# reenvía a Sentry, al mismo proyecto que los del servidor, con source: extension. Así la extensión
# no carga el SDK de Sentry ni pide permiso para otro dominio.
# params: message, stack, context (popover | popup | background), version (de manifest.json).
# Sin sesión también se acepta (un error puede pasar antes de entrar); con sesión, va el id.
class Api::V1::ClientErrorsController < Api::BaseController
  CONTEXTS = %w[popover popup background].freeze

  # un bucle que falla en cada página no debe llenar la cuota de Sentry
  rate_limit to: 20, within: 1.minute

  def create
    error = ExtensionError.build(params[:message], params[:stack])
    user = ApiToken.user_for(request.headers["Authorization"])
    tags = { extension_version: params[:version].to_s.truncate(20),
             extension_context: params[:context].presence_in(CONTEXTS) || "unknown",
             browser: request.user_agent.to_s[%r{(?:Chrome|Edg)/[\d.]+}] }
    # sin SENTRY_DSN (dev, test) no hay scope: queda solo el log
    Sentry.with_scope do |scope|
      scope&.set_user(id: user.id) if user
      scope&.set_tags(tags)
      Rails.error.report(error, handled: false, source: "extension")
    end
    Rails.logger.warn("[extension] #{params[:context]} #{params[:version]}: #{error.message}")
    head :no_content
  end
end
