# Experimento 1 (Michael, 25/12): en «¿cómo digo?», las opciones apenas se sabe la dirección de la búsqueda.
# Hoy la IA escribe antes unos diez campos, casi todos vacíos ahí. Dentro de cada opción, el registro y la
# región van antes que las notas: nadie copia algo vulgar o muy regional sin ver el aviso. Mismo prompt.
Orders.define "opciones",
  schema: begin
    option = Orders.reorder(AiDictionary::TRANSLATION_OPTION_SCHEMA, %w[target_phrase native_translation fit registers region])
    list = { anyOf: [ { type: "array", items: option }, { type: "null" } ] }
    Orders.reorder(AiDictionary::OUTPUT_SCHEMA, %w[detected_case translation_options], add: { translation_options: list })
  end,
  option: %w[target_phrase native_translation fit registers region]
