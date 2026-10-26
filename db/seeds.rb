# Datos de desarrollo: un usuario que aprende español desde el inglés.
# Entrar con dev@coco.test / cocococo. En producción las cuentas se crean en /registro.
return if Rails.env.production?

spanish = Language.for_code!("es")
english = Language.for_code!("en")
user = User.find_or_create_by!(email: "dev@coco.test") { |u| u.name = "Dev"; u.password = "cocococo" }
user.user_languages.find_or_create_by!(language: english) { |ul| ul.native = true }
user.user_languages.find_or_create_by!(language: spanish) { |ul| ul.active = true; ul.fluency_level = 4 }
