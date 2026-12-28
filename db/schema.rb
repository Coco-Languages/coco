# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_26_175827) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "ai_responses", force: :cascade do |t|
    t.bigint "captured_term_id", comment: "La entrada de quien buscó, si la búsqueda es parte de su recorrido (CaptureSearch); nil = solo una consulta (p. ej. para compartir con un amigo). Borrar la entrada borra sus respuestas"
    t.text "question", comment: "nil = la respuesta inicial al capturar; texto = una pregunta de seguimiento"
    t.jsonb "response_json", default: {}, null: false, comment: "La respuesta tal como se mostró (log); el contenido vivo está en senses / sense_translations"
    t.jsonb "meta", default: {}, null: false, comment: "Traza de la búsqueda: modelo, prompt (versión de las instrucciones, PROMPT_FINGERPRINT), segundos y tokens de cada llamada, camino (recycled_from, reused_sense, picker_*, translator_*, late_picker_*), sense_id, lookup_key, lo buscado y su oración. Ver SearchTrace"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", comment: "Quien consultó; nil = anónimo (hoy no hay consultas anónimas). Borrar al usuario borra sus consultas, que llevan sus oraciones (meta.context_sentence)"
    t.bigint "language_id", comment: "El idioma de la palabra (el meta de la consulta)"
    t.bigint "native_language_id", comment: "El idioma en que se explicó"
    t.string "source", default: "generated", null: false, comment: "De dónde salió lo mostrado: generated = llamada completa a la IA; recycled = copia de otra respuesta con la misma llave o el mismo lema; sense = armada de una acepción guardada (con SenseTranslator si faltaba la traducción)"
    t.bigint "origin_response_id", comment: "La generated que escribió este contenido (recycled: la raíz de la cadena; sense: la que dio la acepción). nil en las generated, que son su propio origen, o si no se sabe"
    t.bigint "content_id", comment: "El contenido de Consumir donde tocaste la palabra, si la búsqueda salió de ahí (solo uno de tu biblioteca). nil = búsqueda suelta, extensión o Atajo. Una búsqueda idéntica que reusa la fila guarda el de la primera vez (Michael, 23/12/2026)"
    t.jsonb "corrections", default: [], null: false, comment: "Correcciones a lo que la IA interpretó de ESTE encuentro (la nota «En esta oración», la traducción de la forma, la unidad): [{ revision_id, fields }]; manda la última. response_json queda como se mostró. Vive aquí, y no en sense_revisions, porque habla de la oración de una persona: se borra con su búsqueda"
    t.datetime "rejected_at", comment: "Cuándo quien aprende dijo «¿No es este sentido?». Solo queda si una carta salió de ella; para todo lo demás es como si se hubiera borrado (AiResponse.searches). nil = no rechazada"
    t.datetime "rejection_started_at", comment: "Cuándo empezó un «¿No es este sentido?» que espera a la IA, para que un segundo toque no haga otro. Caduca (SenseRejection::CLAIM); la búsqueda sigue contando hasta que termina (rejected_at). nil = ninguno en curso"
    t.index "((meta ->> 'lemma_key'::text))", name: "index_ai_responses_on_lemma_key"
    t.index "((meta ->> 'lookup_key'::text))", name: "index_ai_responses_on_lookup_key"
    t.index "((meta ->> 'sense_id'::text))", name: "index_ai_responses_on_meta_sense_id"
    t.index "((meta ->> 'sentence_key'::text))", name: "index_ai_responses_on_sentence_key"
    t.index ["captured_term_id"], name: "index_ai_responses_on_captured_term_id"
    t.index ["content_id"], name: "index_ai_responses_on_content_id"
    t.index ["language_id"], name: "index_ai_responses_on_language_id"
    t.index ["native_language_id"], name: "index_ai_responses_on_native_language_id"
    t.index ["origin_response_id"], name: "index_ai_responses_on_origin_response_id"
    t.index ["user_id"], name: "index_ai_responses_on_user_id"
  end

  create_table "captured_terms", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false, comment: "El idioma META de la búsqueda (lo que aprendes), no el del término"
    t.string "term", null: false, comment: "La entrada de la lista: el lema ('correr'), o lo seleccionado si no hay lema"
    t.string "translation", comment: "El gloss ya pegado en una línea, para la lista"
    t.text "context", comment: "La oración donde apareció"
    t.string "context_url", comment: "Solo el origen http(s) de la página (Sense.public_origin); nil en sitios privados"
    t.integer "state", default: 0, null: false, comment: "0 captured, 1 on_list, 2 learned, 3 discarded"
    t.integer "priority_score", comment: "Legado: solo desempate para entradas viejas sin banda"
    t.integer "frequency_level", comment: "Banda de frecuencia de la acepción: número bajo = más frecuente; ordena la lista"
    t.string "transparency", comment: "Sin uso desde 2026-10-26 (cognados fuera del prompt)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sense_id", comment: "La acepción del diccionario a la que apunta la entrada"
    t.string "form", comment: "La forma vista si difiere del lema ('corriste'); se muestra 'correr (corriste)'"
    t.text "note", comment: "Nota libre del usuario sobre esta entrada (una acepción de una palabra). Sale en el dorso de todas sus cartas, nunca en el frente"
    t.datetime "listed_at", comment: "Cuándo entró a la lista (add_to_list!); nil = nunca, o guardada antes del 21/12/2026. Cuenta para Entender y la racha del día"
    t.integer "kind", default: 0, null: false, comment: "0 meaning: qué significa, la palabra está en el idioma que aprendes (o en otro, o no se reconoció). 1 how_to_say: cómo se dice, está en tu idioma. Lo que detectó la IA (detected_case), no la pestaña donde se buscó"
    t.index ["language_id"], name: "index_captured_terms_on_language_id"
    t.index ["sense_id"], name: "index_captured_terms_on_sense_id"
    t.index ["user_id", "language_id", "state"], name: "index_captured_terms_on_user_id_and_language_id_and_state"
    t.index ["user_id"], name: "index_captured_terms_on_user_id"
  end

  create_table "contents", comment: "Algo que se consume o se produce en un idioma (Michael, 23/12/2026: Coco es multimedia). Hoy, el texto que pegas en Consumir (una letra, un artículo, un chat); más adelante, la transcripción de un audio o video. Es compartible: la relación de cada persona con él va en user_contents, así que tu output puede ser el input de otro sin copiar el texto", force: :cascade do |t|
    t.bigint "language_id", null: false, comment: "El idioma del contenido (el que se aprende con él)"
    t.bigint "added_by_id", comment: "Quién lo subió a Coco. No es su autor (el cantante de una canción, quien escribió el artículo): eso irá en su propia columna (Michael, 23/12/2026). nil si esa cuenta se borró y el contenido sigue en la biblioteca de otros"
    t.string "title", null: false, comment: "Sale de las primeras palabras si no se escribe uno"
    t.text "body", null: false, comment: "El texto tal cual se pegó (letra de canción, artículo, transcripción, chat)"
    t.string "source", comment: "De dónde viene, opcional: un enlace o un nombre ('Bad Bunny, Tití me preguntó')"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "sample_key", comment: "La lectura de Coco de la que salió este contenido (la clave en config/sample_contents.yml, p. ej. 'es-ahorita'); nil = lo pegó alguien. Con ella sale su foto y deja de salir en «Descubre»"
    t.index ["added_by_id"], name: "index_contents_on_added_by_id"
    t.index ["language_id"], name: "index_contents_on_language_id"
  end

  create_table "flashcard_repetitions", force: :cascade do |t|
    t.bigint "flashcard_id", null: false
    t.integer "quality", comment: "La nota FSRS: 1 Mal, 2 Regular, 3 Bien, 4 Fácil"
    t.float "interval", comment: "Días (float) que la carta llevaba agendada antes de este repaso"
    t.float "ease", comment: "Legado SM-2: sin uso desde FSRS (2026-10-30)"
    t.integer "days_late", comment: "Días de atraso respecto a la fecha prevista (solo repasos de cartas graduadas)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "scheduler", comment: "Qué planificador agendó este repaso, con versión y parámetros (Fsrs::SCHEDULER, p. ej. 'fsrs-6.3.2-default')"
    t.integer "state", comment: "Estado FSRS de la carta ANTES del repaso: 1 learning, 2 review, 3 relearning. Retención real = aciertos (quality > 1) entre los repasos con state 2"
    t.float "retrievability", comment: "Probabilidad de recordarla que FSRS predecía al momento del repaso (0-1; 0 si era nueva)"
    t.float "stability", comment: "Stability (días) DESPUÉS del repaso"
    t.float "difficulty", comment: "Difficulty (1-10) DESPUÉS del repaso"
    t.integer "hints_used", default: 0, null: false, comment: "Cuántas pistas (CardHints) abriste antes de calificar, 0 = ninguna. Con alguna no hay easy; si una era oración, solo wrong o hard"
    t.index ["flashcard_id"], name: "index_flashcard_repetitions_on_flashcard_id"
  end

  create_table "flashcards", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false
    t.bigint "captured_term_id"
    t.integer "card_type", null: false, comment: "0 definition, 1 term_translation, 2 phrase_translation, 3 custom (carta propia: la escribe el estudiante, sin entrada)"
    t.text "front", null: false, comment: "Texto propio de la carta. Solo lo cambian su dueño, o una corrección publicada de su acepción si nadie lo había editado (SenseCorrection)"
    t.text "back", null: false, comment: "Texto propio de la carta. Solo lo cambian su dueño, o una corrección publicada de su acepción si nadie lo había editado (SenseCorrection)"
    t.jsonb "extra", default: {}, null: false, comment: "Pista opcional ('hint'). En una carta propia también 'note' (la nota del dorso) y 'review' (cómo nació la carta: checked; si se revisó, ok, reason, suggested, chosen tuya|coco, draft = tu carta antes de la revisión, prompt_version, meta con modelo y segundos; siempre first_saved = la carta tal como se guardó la primera vez, que editarla no cambia)"
    t.datetime "next_action_date"
    t.datetime "last_action_date"
    t.integer "repetition_streak"
    t.integer "last_action_quality", comment: "La última nota FSRS: 1 Mal, 2 Regular, 3 Bien, 4 Fácil"
    t.integer "step", comment: "Paso de aprendizaje en learning/relearning (índice en Fsrs::LEARNING_STEPS o RELEARNING_STEPS); nil en review"
    t.float "interval", comment: "Días (float) hasta el próximo repaso"
    t.float "ease_factor", comment: "Legado SM-2: sin uso desde FSRS (2026-10-30)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "state", default: 1, null: false, comment: "FSRS: 1 learning (nueva o aprendiendo), 2 review (graduada), 3 relearning (fallada, reaprendiendo)"
    t.float "stability", comment: "FSRS: días hasta que la probabilidad de recordarla baja al 90%. nil = nunca estudiada"
    t.float "difficulty", comment: "FSRS: 1 (fácil) a 10 (difícil). nil = nunca estudiada"
    t.text "context", comment: "La oración de la búsqueda de donde salió la carta (la respuesta que se veía al crearla). nil = sin oración: no se toma la de la entrada (Michael, 23/12/2026). Las cartas de antes del 24/12/2026 se rellenaron con la oración de su entrada"
    t.bigint "content_id", comment: "El contenido de Consumir de donde salió la búsqueda de la carta (ai_responses.content_id de esa respuesta, ya validado como de tu biblioteca). nil = de otra parte"
    t.bigint "ai_response_id", comment: "La búsqueda exacta de donde salió la carta: de ella leen las pistas, la región y «Ver más». nil = no se sabe (cartas de antes del 26/12/2026 cuya entrada tenía varias búsquedas) o carta propia; no se adivina"
    t.index ["ai_response_id"], name: "index_flashcards_on_ai_response_id"
    t.index ["captured_term_id"], name: "index_flashcards_on_captured_term_id"
    t.index ["content_id"], name: "index_flashcards_on_content_id"
    t.index ["language_id"], name: "index_flashcards_on_language_id"
    t.index ["user_id", "language_id", "next_action_date"], name: "idx_on_user_id_language_id_next_action_date_3e868c1759"
    t.index ["user_id"], name: "index_flashcards_on_user_id"
  end

  create_table "inflections", force: :cascade do |t|
    t.bigint "language_id", null: false
    t.string "form", null: false, comment: "Forma conjugada o flexionada, en minúsculas ('fui'); puede tener varios lemas (ir, ser)"
    t.bigint "lemma_id", null: false
    t.string "source", null: false, comment: "'list' = sembrada de lemmatization-lists (LemmaList); 'ai' = la dijo el AI Dictionary"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id", "form", "lemma_id"], name: "index_inflections_on_language_id_and_form_and_lemma_id", unique: true
    t.index ["lemma_id"], name: "index_inflections_on_lemma_id"
  end

  create_table "invitations", comment: "Una invitación a Coco para una sola persona: registrarse sin INVITE_CODE. Por ahora solo la crea un admin desde la vista previa de una definición compartida", force: :cascade do |t|
    t.string "token", null: false, comment: "La parte secreta del link (?i=token, has_secure_token). Independiente del token de la definición: la misma definición puede ir a cinco amigos e invitar solo a dos"
    t.bigint "created_by_id", null: false, comment: "Quien invitó (hoy, un admin de ADMIN_EMAILS)"
    t.bigint "shared_definition_id", comment: "La definición compartida con la que viaja la invitación; nil = invitación suelta (todavía no se crean)"
    t.bigint "redeemed_by_id", comment: "Quien se registró con ella. Solo un registro exitoso la gasta (abrir el link o la vista previa de WhatsApp no)"
    t.datetime "redeemed_at", comment: "Cuándo se usó; nil = sigue abierta. Se marca con un UPDATE ... WHERE redeemed_at IS NULL (atómico: dos registros a la vez, solo uno entra)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_invitations_on_created_by_id"
    t.index ["redeemed_by_id"], name: "index_invitations_on_redeemed_by_id"
    t.index ["shared_definition_id"], name: "index_invitations_on_shared_definition_id"
    t.index ["token"], name: "index_invitations_on_token", unique: true
  end

  create_table "languages", force: :cascade do |t|
    t.string "name", null: false
    t.string "code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "lemmas_imported_at"
  end

  create_table "lemmas", force: :cascade do |t|
    t.bigint "language_id", null: false
    t.string "text", null: false, comment: "Cómo se muestra ('echar de menos')"
    t.string "key", null: false, comment: "Versión normalizada en minúsculas para buscar y deduplicar"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id", "key"], name: "index_lemmas_on_language_id_and_key", unique: true
    t.index ["language_id"], name: "index_lemmas_on_language_id"
  end

  create_table "reports", comment: "\"Algo raro\": un usuario marca una respuesta o una carta que está mal. Las lee /admin/busquedas", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "captured_term_id", comment: "La entrada reportada (o la de la carta); nil si se borró"
    t.bigint "flashcard_id", comment: "La carta reportada desde el estudio; nil si se reportó la respuesta"
    t.bigint "ai_response_id", comment: "La respuesta que vio; nil si no se sabe (una carta sin búsqueda conocida) o se borró"
    t.string "source", null: false, comment: "Desde dónde: term (página del término), card (estudio) o extension (popover)"
    t.text "note", comment: "Lo que escribió el usuario; opcional"
    t.jsonb "snapshot", default: {}, null: false, comment: "Lo que vio al reportar (entrada, gloss, carta): las cartas se editan y las acepciones se fusionan"
    t.datetime "resolved_at", comment: "Cuándo se revisó; nil = pendiente"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ai_response_id"], name: "index_reports_on_ai_response_id"
    t.index ["captured_term_id"], name: "index_reports_on_captured_term_id"
    t.index ["flashcard_id"], name: "index_reports_on_flashcard_id"
    t.index ["user_id"], name: "index_reports_on_user_id"
  end

  create_table "revoked_tokens", force: :cascade do |t|
    t.string "jti", null: false, comment: "Id de un JWT de la extensión cerrado con logout: ese token ya no entra"
    t.datetime "exp"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jti"], name: "index_revoked_tokens_on_jti", unique: true
  end

  create_table "sense_examples", force: :cascade do |t|
    t.bigint "sense_id", null: false
    t.bigint "user_id", null: false
    t.bigint "ai_response_id"
    t.text "sentence", comment: "La oración real donde alguien encontró esta acepción"
    t.string "context_url", comment: "Solo el origen http(s); nil en sitios privados. Sin él, no se muestra a otros usuarios"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "contextual_meaning", comment: "Lo que esta oración añade, en el idioma meta (nota 'En esta oración')"
    t.text "contextual_meaning_native", comment: "La misma nota en el idioma nativo de quien la vio"
    t.bigint "native_language_id", comment: "El idioma de contextual_meaning_native"
    t.index ["ai_response_id"], name: "index_sense_examples_on_ai_response_id"
    t.index ["native_language_id"], name: "index_sense_examples_on_native_language_id"
    t.index ["sense_id"], name: "index_sense_examples_on_sense_id"
    t.index ["user_id"], name: "index_sense_examples_on_user_id"
  end

  create_table "sense_revisions", comment: "Cada corrección publicada de una acepción, o su deshacer: qué decía, qué dice y qué cartas y entradas cambiaron. Solo se agrega, nunca se edita", force: :cascade do |t|
    t.bigint "sense_id", null: false, comment: "La acepción corregida"
    t.bigint "undoes_id", comment: "Si esta fila deshace otra, cuál; nil = una corrección"
    t.text "reason", null: false, comment: "Por qué se corrigió"
    t.jsonb "before", null: false, comment: "Lo que decía: data (senses.data) y translations ({ id del idioma nativo => sense_translations.data })"
    t.jsonb "after", null: false, comment: "Lo que pasó a decir, con la misma forma que before"
    t.jsonb "cards", default: [], null: false, comment: "Las cartas que cambiaron: [{ id, before: [frente, dorso], after: [frente, dorso] }]. Una editada por su dueño nunca está"
    t.jsonb "entries", default: [], null: false, comment: "Las entradas cuyo gloss de la lista cambió: [{ id, before, after }]"
    t.datetime "created_at", null: false
    t.index ["sense_id"], name: "index_sense_revisions_on_sense_id"
    t.index ["undoes_id"], name: "index_sense_revisions_on_undoes_id", unique: true
  end

  create_table "sense_translations", force: :cascade do |t|
    t.bigint "sense_id", null: false
    t.bigint "native_language_id"
    t.jsonb "data", default: {}, null: false, comment: "La parte de UN idioma nativo: gloss_translation, primary_meaning, base_meaning, base_connection, example_translations (Sense.native_part)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["native_language_id"], name: "index_sense_translations_on_native_language_id"
    t.index ["sense_id", "native_language_id"], name: "index_sense_translations_on_sense_id_and_native_language_id", unique: true
  end

  create_table "senses", force: :cascade do |t|
    t.bigint "language_id", null: false, comment: "El idioma meta: una acepción por idioma meta, compartida por todos los usuarios y nativos"
    t.jsonb "data", default: {}, null: false, comment: "Solo la parte en el idioma meta: disambiguator, significado, base_meaning/base_connection, ejemplos, banda, registro, región, understood_by (Sense.target_part)"
    t.integer "sense_examples_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "lemma_id", null: false
    t.bigint "merged_into_id", comment: "Si se fusionó: la acepción que la absorbió. Queda como historial; Sense.live la excluye"
    t.datetime "merged_at", comment: "Cuándo se fusionó"
    t.jsonb "merge_meta", comment: "Por qué se fusionó: model, choice (1 = primer candidato), candidates (ids comparados) y, tras un '¿No es este sentido?', rejected_id y sentence. folded_terms = { id de la entrada que desapareció => la que quedó }, para una pantalla abierta con el id viejo (CapturedTerm.find_surviving)"
    t.index ["language_id"], name: "index_senses_on_language_id"
    t.index ["lemma_id"], name: "index_senses_on_lemma_id"
    t.index ["merged_into_id"], name: "index_senses_on_merged_into_id"
  end

  create_table "shared_definition_feedbacks", comment: "Lo que dijo quien recibió una definición compartida: ¿le quedó clara? Sin cuenta. Para mejorar las instrucciones del diccionario (por ahora se mira en la consola)", force: :cascade do |t|
    t.bigint "shared_definition_id", null: false, comment: "La definición exacta que vio (copia congelada)"
    t.boolean "helpful", null: false, comment: "true = 👍 sí le quedó claro; false = 👎 no del todo"
    t.text "note", comment: "Solo con 👎, opcional: qué parte no le quedó clara, en sus palabras"
    t.bigint "user_id", comment: "Quien opinó si tenía sesión; casi siempre nil (no hace falta cuenta)"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shared_definition_id"], name: "index_shared_definition_feedbacks_on_shared_definition_id"
    t.index ["user_id"], name: "index_shared_definition_feedbacks_on_user_id"
  end

  create_table "shared_definitions", comment: "Una definición compartida con un link público (/d/:token), p. ej. buscada para un amigo. Copia congelada: las acepciones se fusionan y las respuestas cambian, el link no", force: :cascade do |t|
    t.bigint "user_id", null: false, comment: "Quien la compartió"
    t.bigint "captured_term_id", comment: "La entrada de quien compartió de donde salió; nil si se borró"
    t.bigint "sense_id", comment: "La acepción que se explicó, tal como era al compartir (no sigue las fusiones: para eso, senses.merged_into_id). nil si la búsqueda no tuvo acepción (sin oración, frase entera, error del elegidor)"
    t.string "token", null: false, comment: "La parte secreta del link /d/:token (has_secure_token): sin él la página no se encuentra"
    t.bigint "language_id", null: false, comment: "El idioma de la palabra (el meta de la búsqueda)"
    t.bigint "native_language_id", null: false, comment: "El idioma en que se explica: el de quien la recibe. La página pública sale en ese idioma si la interfaz lo tiene"
    t.string "word", null: false, comment: "Lo que se buscó, tal cual"
    t.text "context", comment: "La oración que se pegó con la búsqueda; se muestra en la página pública"
    t.jsonb "summary", default: {}, null: false, comment: "La cabeza como la pinta dictionary/_term_head (TermSummary, sin veredicto: no sabemos el nivel de quien la recibe)"
    t.jsonb "response_json", default: {}, null: false, comment: "La respuesta completa (forma de AiDictionary) al compartir"
    t.integer "views_count", default: 0, null: false, comment: "Cuántas veces se abrió el link sin ser quien lo compartió"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "ai_response_id", comment: "La consulta que produjo la explicación compartida: su modelo y prompt (o los de su origin_response), y si fue generated, recycled o sense. response_json sigue siendo la copia congelada"
    t.index ["ai_response_id"], name: "index_shared_definitions_on_ai_response_id"
    t.index ["captured_term_id"], name: "index_shared_definitions_on_captured_term_id"
    t.index ["language_id"], name: "index_shared_definitions_on_language_id"
    t.index ["native_language_id"], name: "index_shared_definitions_on_native_language_id"
    t.index ["sense_id"], name: "index_shared_definitions_on_sense_id"
    t.index ["token"], name: "index_shared_definitions_on_token", unique: true
    t.index ["user_id"], name: "index_shared_definitions_on_user_id"
  end

  create_table "user_contents", comment: "La relación de una persona con un contenido: está en su biblioteca, y lo consume (input) o lo produjo (output). Compartir = otra fila para otra persona con el mismo contenido. Los borradores, las correcciones y el feedback de quien escribe irán aquí, privados (Michael, 23/12/2026)", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "content_id", null: false
    t.string "kind", default: "input", null: false, comment: "'input' = lo consumes (Consumir; hoy, texto pegado); 'output' = lo produjiste tú (Comunicarte, todavía no existe)"
    t.datetime "created_at", null: false, comment: "Cuándo lo agregaste a tu biblioteca: cuenta como día de aprendizaje (DailyActivity)"
    t.datetime "updated_at", null: false
    t.index ["content_id"], name: "index_user_contents_on_content_id"
    t.index ["user_id", "content_id"], name: "index_user_contents_on_user_id_and_content_id", unique: true
    t.index ["user_id", "created_at"], name: "index_user_contents_on_user_id_and_created_at"
  end

  create_table "user_languages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false
    t.boolean "native", default: false, null: false, comment: "Idioma nativo del usuario"
    t.boolean "active", default: false, null: false, comment: "El idioma que está aprendiendo ahora (la web opera sobre este)"
    t.integer "fluency_level", comment: "Nivel del usuario en ese idioma, en las mismas bandas que frequency_level"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id"], name: "index_user_languages_on_language_id"
    t.index ["user_id", "language_id"], name: "index_user_languages_on_user_id_and_language_id", unique: true
    t.index ["user_id"], name: "index_user_languages_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", null: false
    t.string "password_digest", null: false
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "time_zone", comment: "Zona horaria IANA del navegador ('America/New_York'); nil = la de la app (Nueva York). El día de estudio empieza a las 4 am en ella (Fsrs::DAY_START_HOUR)"
    t.integer "daily_new_words_goal", comment: "Meta de palabras nuevas al día (Consumir en el inicio: palabras distintas que llegan a tu lista o tu mazo), la que elige en la bienvenida; nil = 7 (DailyActivity::DEFAULT_NEW_WORDS_GOAL)"
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "ai_responses", "ai_responses", column: "origin_response_id", on_delete: :nullify
  add_foreign_key "ai_responses", "captured_terms"
  add_foreign_key "ai_responses", "contents", on_delete: :nullify
  add_foreign_key "ai_responses", "languages"
  add_foreign_key "ai_responses", "languages", column: "native_language_id"
  add_foreign_key "ai_responses", "users", on_delete: :cascade
  add_foreign_key "captured_terms", "languages"
  add_foreign_key "captured_terms", "senses", on_delete: :nullify
  add_foreign_key "captured_terms", "users"
  add_foreign_key "contents", "languages"
  add_foreign_key "contents", "users", column: "added_by_id", on_delete: :nullify
  add_foreign_key "flashcard_repetitions", "flashcards", on_delete: :cascade
  add_foreign_key "flashcards", "ai_responses", on_delete: :nullify
  add_foreign_key "flashcards", "captured_terms", on_delete: :nullify
  add_foreign_key "flashcards", "contents", on_delete: :nullify
  add_foreign_key "flashcards", "languages"
  add_foreign_key "flashcards", "users"
  add_foreign_key "inflections", "languages"
  add_foreign_key "inflections", "lemmas", on_delete: :cascade
  add_foreign_key "invitations", "shared_definitions", on_delete: :nullify
  add_foreign_key "invitations", "users", column: "created_by_id"
  add_foreign_key "invitations", "users", column: "redeemed_by_id", on_delete: :nullify
  add_foreign_key "lemmas", "languages"
  add_foreign_key "reports", "ai_responses", on_delete: :nullify
  add_foreign_key "reports", "captured_terms", on_delete: :nullify
  add_foreign_key "reports", "flashcards", on_delete: :nullify
  add_foreign_key "reports", "users"
  add_foreign_key "sense_examples", "ai_responses", on_delete: :nullify
  add_foreign_key "sense_examples", "languages", column: "native_language_id"
  add_foreign_key "sense_examples", "senses", on_delete: :cascade
  add_foreign_key "sense_examples", "users", on_delete: :cascade
  add_foreign_key "sense_revisions", "sense_revisions", column: "undoes_id"
  add_foreign_key "sense_revisions", "senses"
  add_foreign_key "sense_translations", "languages", column: "native_language_id"
  add_foreign_key "sense_translations", "senses", on_delete: :cascade
  add_foreign_key "senses", "languages"
  add_foreign_key "senses", "lemmas"
  add_foreign_key "senses", "senses", column: "merged_into_id"
  add_foreign_key "shared_definition_feedbacks", "shared_definitions", on_delete: :cascade
  add_foreign_key "shared_definition_feedbacks", "users", on_delete: :nullify
  add_foreign_key "shared_definitions", "ai_responses", on_delete: :nullify
  add_foreign_key "shared_definitions", "captured_terms", on_delete: :nullify
  add_foreign_key "shared_definitions", "languages"
  add_foreign_key "shared_definitions", "languages", column: "native_language_id"
  add_foreign_key "shared_definitions", "senses"
  add_foreign_key "shared_definitions", "users"
  add_foreign_key "user_contents", "contents"
  add_foreign_key "user_contents", "users"
  add_foreign_key "user_languages", "languages"
  add_foreign_key "user_languages", "users"
end
