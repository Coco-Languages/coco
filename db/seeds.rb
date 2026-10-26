# Datos de desarrollo: un usuario que aprende español desde el inglés.
# Entrar con dev@coco.test / cocococo. En producción los datos vienen de `bin/rails import:old_app`.
return if Rails.env.production?

spanish = Language.find_or_create_by!(name: "Español", code: "es")
english = Language.find_or_create_by!(name: "Inglés", code: "en")
user = User.find_or_create_by!(email: "dev@coco.test") { |u| u.name = "Dev"; u.password = "cocococo" }
user.user_languages.find_or_create_by!(language: english) { |ul| ul.native = true }
user.user_languages.find_or_create_by!(language: spanish) { |ul| ul.active = true; ul.fluency_level = 4 }
