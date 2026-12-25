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

# Segunda vuelta: lo mismo, pero antes de las opciones la IA escribe en qué idioma va su traducción. Con «opciones»
# es lo primero que traduce, sin nada antes que fije el idioma, y a un nativo de portugués le salía en inglés.
Orders.define "opciones-idioma",
  schema: Orders.reorder(Orders::ALL["opciones"].schema, %w[detected_case translation_language], add: { translation_language: { type: "string" } }),
  prompt: lambda { |text|
    Orders.insert(text, "   native_translation is what the option means ON ITS OWN", <<~PROMPT.indent(3))
      translation_language: the name of the native language. Every native_translation
      and usage_note_native_lang is written in that language.
    PROMPT
  },
  option: Orders::ALL["opciones"].option
