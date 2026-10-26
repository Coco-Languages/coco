# El esquema de la V1. Viene de la app vieja (cocomio-languages) con un cambio de fondo:
# LanguageRole desaparece. La lista y el mazo cuelgan de usuario + idioma meta, y los idiomas de
# cada quien (nativo, nivel, activo) viven en user_languages. Los datos viejos entran con
# `bin/rails import:old_app` (lib/tasks/import_old_app.rake).
class CreateSchema < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :email, null: false
      t.string :password_digest, null: false
      t.string :name
      t.timestamps
      t.index :email, unique: true
    end

    create_table :languages do |t|
      t.string :name, null: false
      t.string :code # ISO 639-1: "es", "en"
      t.timestamps
    end

    # "Mis idiomas": los que hablas y los que estudias. Configuración del usuario, no permisos.
    create_table :user_languages do |t|
      t.references :user, null: false, foreign_key: true
      t.references :language, null: false, foreign_key: true
      t.boolean :native, null: false, default: false
      t.boolean :active, null: false, default: false # el idioma meta con el que abre la app
      t.integer :fluency_level # 1-10, misma escala que frequency_level
      t.timestamps
      t.index %i[user_id language_id], unique: true
    end

    create_table :captured_terms do |t|
      t.references :user, null: false, foreign_key: true
      t.references :language, null: false, foreign_key: true # el idioma META de la búsqueda
      t.string :term, null: false
      t.string :translation
      t.text :context
      t.string :context_url
      t.integer :state, null: false, default: 0
      t.integer :priority_score
      t.integer :frequency_level
      t.string :transparency
      t.timestamps
      t.index %i[user_id language_id state]
    end

    create_table :ai_responses do |t|
      t.references :captured_term, null: false, foreign_key: true
      t.text :question
      t.jsonb :response_json, null: false, default: {}
      t.jsonb :meta, null: false, default: {}
      t.timestamps
    end
    # la llave de reciclaje de búsquedas (CaptureSearch#recycle)
    add_index :ai_responses, "(meta->>'lookup_key')", name: "index_ai_responses_on_lookup_key"

    create_table :flashcards do |t|
      t.references :user, null: false, foreign_key: true
      t.references :language, null: false, foreign_key: true
      t.references :captured_term, foreign_key: { on_delete: :nullify }
      t.integer :card_type, null: false
      t.text :front, null: false
      t.text :back, null: false
      t.jsonb :extra, null: false, default: {}
      t.datetime :next_action_date
      t.datetime :last_action_date
      t.integer :repetition_streak
      t.integer :last_action_quality
      t.integer :step
      t.float :interval
      t.float :ease_factor
      t.timestamps
      t.index %i[user_id language_id next_action_date]
    end

    create_table :flashcard_repetitions do |t|
      t.references :flashcard, null: false, foreign_key: { on_delete: :cascade }
      t.integer :quality
      t.float :interval
      t.float :ease
      t.integer :days_late
      t.timestamps
    end

    # JWT revocados al cerrar sesión desde la extensión
    create_table :revoked_tokens do |t|
      t.string :jti, null: false
      t.datetime :exp
      t.timestamps
      t.index :jti, unique: true
    end
  end
end
