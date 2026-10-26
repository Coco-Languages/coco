# Las tablas de la V1, copiadas tal cual de la app vieja (cocomio-languages/db/schema.rb).
#
# Solo para desarrollo y test. En producción esta app usa la base de la app vieja, que ya tiene
# estas tablas (y muchas más): ahí NO se corre db:migrate. Ver CLAUDE.md.
class CreateV1Tables < ActiveRecord::Migration[8.1]
  def change
    create_table "users" do |t|
      t.string "email", default: "", null: false
      t.string "encrypted_password", default: "", null: false
      t.string "name"
      t.string "interface_language"
      t.datetime "confirmed_at"
      t.timestamps
      t.index ["email"], unique: true
    end

    create_table "languages" do |t|
      t.string "name"
      t.string "unicode"
      t.integer "state", default: 0
      t.timestamps
    end

    create_table "language_roles" do |t|
      t.bigint "user_id"
      t.bigint "language_id"
      t.boolean "is_native"
      t.boolean "is_active"
      t.boolean "is_teacher", default: false
      t.integer "fluency_level"
      t.timestamps
      t.index ["language_id"]
      t.index ["user_id"]
    end

    create_table "captured_terms" do |t|
      t.string "term"
      t.string "translation"
      t.bigint "language_role_id"
      t.string "contextable_type"
      t.bigint "contextable_id"
      t.string "context_url"
      t.text "context"
      t.integer "state", default: 0, null: false
      t.integer "priority_score"
      t.integer "frequency_level"
      t.string "transparency"
      t.datetime "created_at", default: -> { "now()" }, null: false
      t.datetime "updated_at", default: -> { "now()" }, null: false
      t.index ["contextable_type", "contextable_id"]
      t.index ["language_role_id"]
    end

    create_table "ai_responses" do |t|
      t.bigint "captured_term_id"
      t.text "question"
      t.jsonb "response_json", default: {}
      t.jsonb "meta", default: {}
      t.timestamps
      t.index ["captured_term_id"]
    end

    create_table "flashcards" do |t|
      t.bigint "language_role_id"
      t.bigint "captured_term_id"
      t.integer "card_type", null: false
      t.text "front", null: false
      t.text "back", null: false
      t.jsonb "extra", default: {}, null: false
      t.datetime "next_action_date"
      t.datetime "last_action_date"
      t.integer "repetition_streak"
      t.boolean "last_guess_true"
      t.integer "last_action_quality"
      t.integer "step"
      t.float "interval"
      t.float "ease_factor"
      t.timestamps
      t.index ["captured_term_id"]
      t.index ["language_role_id"]
      t.index ["next_action_date"]
    end

    create_table "flashcard_repetitions" do |t|
      t.bigint "flashcard_id"
      t.integer "quality"
      t.float "interval"
      t.float "ease"
      t.integer "days_late"
      t.timestamps
      t.index ["flashcard_id"]
    end

    create_table "jwt_blacklists" do |t|
      t.string "jti"
      t.datetime "exp"
      t.timestamps
      t.index ["jti"]
    end
  end
end
