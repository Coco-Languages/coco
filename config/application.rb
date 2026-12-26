require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Coco
  # La vista previa de un PR en Railway (PR environments): cada PR levanta su copia de la app, con su
  # propio Postgres pero con las variables de producción que no estén selladas. Railway pone el nombre
  # del entorno ("production" en producción, "coco-pr-89" en una vista previa). COCO_PREVIEW=1 la
  # simula en local, y solo ahí (check_preview_override!). En la vista previa: ninguna llave de
  # producción (PRODUCTION_SECRETS, ver abajo), respuestas enlatadas en vez de IA (AiDictionary.lookup),
  # sin listas de formas (lemmas:import), una base que tiene que ser suya (PreviewDatabase) y una
  # cuenta con datos de prueba (preview:seed).
  # Ver docs/production-and-previews.md › "Preview mode".
  def self.preview?
    check_preview_override!
    name = ENV["RAILWAY_ENVIRONMENT_NAME"].to_s
    return name != "production" unless name.empty?

    ENV["COCO_PREVIEW"] == "1"
  end

  # COCO_PREVIEW es solo para simular una vista previa en local. En producción (o en cualquier
  # entorno de Railway) encendería el modo vista previa sobre la base de producción, y su marca
  # ("production") hasta pasaría PreviewDatabase: la app no arranca con esa combinación.
  def self.check_preview_override!
    return if ENV["COCO_PREVIEW"].to_s.empty?
    return if ENV["RAILWAY_ENVIRONMENT_NAME"].to_s.empty? && Rails.env.local?

    raise "COCO_PREVIEW solo vale en local (development o test, fuera de Railway): " \
          "quítala de las variables de este entorno"
  end

  # Llaves y credenciales de producción. Lo correcto es sellarlas en Railway (las selladas no se copian
  # a una vista previa); si alguna llega igual, la vista previa la borra de su ENV al arrancar, antes
  # de que Rails o la app la lean, y nunca cae en ella.
  PRODUCTION_SECRETS = %w[SECRET_KEY_BASE JWT_SECRET RAILS_MASTER_KEY ANTHROPIC_API_KEY OPENAI_API_KEY
                          READONLY_SQL_TOKEN].freeze
  PRODUCTION_SECRETS.each { |key| ENV.delete(key) } if preview?

  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # La zona por defecto (Michael, 2026-10-30): la de quien aún no mandó la suya desde el navegador
    # (cookie tz, ApplicationController#use_time_zone). La base de datos sigue en UTC.
    config.time_zone = "America/New_York"
    # config.eager_load_paths << Rails.root.join("extras")

    # La interfaz en inglés, español y francés. Sin señal (sin sesión ni Accept-Language), español,
    # como era antes. Ver ApplicationController#ui_locale.
    config.i18n.available_locales = %i[en es fr]
    config.i18n.default_locale = :es
    config.i18n.fallbacks = [ :es ]

    # Con el SECRET_KEY_BASE de producción, una cookie de sesión de la vista previa (user_id 1)
    # entraría como el usuario 1 de verdad. La vista previa firma con una llave suya, al azar en cada
    # arranque (redesplegar cierra las sesiones de prueba, nada más); ApiToken firma con ella también.
    config.secret_key_base = SecureRandom.hex(64) if Coco.preview?

    # Don't generate system test files.
    config.generators.system_tests = nil
  end
end
