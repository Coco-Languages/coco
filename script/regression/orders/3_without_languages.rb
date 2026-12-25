# ¿La línea que nombra el idioma de cada campo (coco#113) empeora algo? La app sin esa línea, para comparar en la
# misma corrida. En «¿cómo digo?» la app no la manda, así que ahí las dos versiones son iguales.
Orders.define "sin-linea", message: ->(text, _search) { text.lines.reject { |line| line.start_with?("field_languages:") }.join.chomp }
