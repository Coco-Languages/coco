# Datos de desarrollo: un usuario que aprende español desde el inglés.
# Entrar con dev@coco.test / cocococo. (En producción la base es la de la app vieja: no se siembra.)
return if Rails.env.production?

spanish = Language.find_or_create_by!(name: "Español", unicode: "es")
english = Language.find_or_create_by!(name: "Inglés", unicode: "en")
user = User.find_or_create_by!(email: "dev@coco.test") { |u| u.name = "Dev"; u.password = "cocococo" }
user.language_roles.find_or_create_by!(language: english, is_native: true, is_active: false)
user.language_roles.find_or_create_by!(language: spanish, is_native: false) { |r| r.is_active = true; r.fluency_level = 4 }
