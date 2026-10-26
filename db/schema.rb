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

ActiveRecord::Schema[8.1].define(version: 2026_10_26_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "ai_responses", force: :cascade do |t|
    t.bigint "captured_term_id"
    t.text "question"
    t.jsonb "response_json", default: {}
    t.jsonb "meta", default: {}
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["captured_term_id"], name: "index_ai_responses_on_captured_term_id"
  end

  create_table "captured_terms", force: :cascade do |t|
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
    t.index ["contextable_type", "contextable_id"], name: "index_captured_terms_on_contextable_type_and_contextable_id"
    t.index ["language_role_id"], name: "index_captured_terms_on_language_role_id"
  end

  create_table "flashcard_repetitions", force: :cascade do |t|
    t.bigint "flashcard_id"
    t.integer "quality"
    t.float "interval"
    t.float "ease"
    t.integer "days_late"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["flashcard_id"], name: "index_flashcard_repetitions_on_flashcard_id"
  end

  create_table "flashcards", force: :cascade do |t|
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
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["captured_term_id"], name: "index_flashcards_on_captured_term_id"
    t.index ["language_role_id"], name: "index_flashcards_on_language_role_id"
    t.index ["next_action_date"], name: "index_flashcards_on_next_action_date"
  end

  create_table "jwt_blacklists", force: :cascade do |t|
    t.string "jti"
    t.datetime "exp"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jti"], name: "index_jwt_blacklists_on_jti"
  end

  create_table "language_roles", force: :cascade do |t|
    t.bigint "user_id"
    t.bigint "language_id"
    t.boolean "is_native"
    t.boolean "is_active"
    t.boolean "is_teacher", default: false
    t.integer "fluency_level"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id"], name: "index_language_roles_on_language_id"
    t.index ["user_id"], name: "index_language_roles_on_user_id"
  end

  create_table "languages", force: :cascade do |t|
    t.string "name"
    t.string "unicode"
    t.integer "state", default: 0
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name"
    t.string "interface_language"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
  end
end
