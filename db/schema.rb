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

ActiveRecord::Schema[8.1].define(version: 2026_10_27_000002) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "ai_responses", force: :cascade do |t|
    t.bigint "captured_term_id", null: false
    t.text "question"
    t.jsonb "response_json", default: {}, null: false
    t.jsonb "meta", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "((meta ->> 'lookup_key'::text))", name: "index_ai_responses_on_lookup_key"
    t.index ["captured_term_id"], name: "index_ai_responses_on_captured_term_id"
  end

  create_table "captured_terms", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false
    t.string "term", null: false
    t.string "translation"
    t.text "context"
    t.string "context_url"
    t.integer "state", default: 0, null: false
    t.integer "priority_score"
    t.integer "frequency_level"
    t.string "transparency"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sense_id"
    t.string "form"
    t.index ["language_id"], name: "index_captured_terms_on_language_id"
    t.index ["sense_id"], name: "index_captured_terms_on_sense_id"
    t.index ["user_id", "language_id", "state"], name: "index_captured_terms_on_user_id_and_language_id_and_state"
    t.index ["user_id"], name: "index_captured_terms_on_user_id"
  end

  create_table "flashcard_repetitions", force: :cascade do |t|
    t.bigint "flashcard_id", null: false
    t.integer "quality"
    t.float "interval"
    t.float "ease"
    t.integer "days_late"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["flashcard_id"], name: "index_flashcard_repetitions_on_flashcard_id"
  end

  create_table "flashcards", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false
    t.bigint "captured_term_id"
    t.integer "card_type", null: false
    t.text "front", null: false
    t.text "back", null: false
    t.jsonb "extra", default: {}, null: false
    t.datetime "next_action_date"
    t.datetime "last_action_date"
    t.integer "repetition_streak"
    t.integer "last_action_quality"
    t.integer "step"
    t.float "interval"
    t.float "ease_factor"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["captured_term_id"], name: "index_flashcards_on_captured_term_id"
    t.index ["language_id"], name: "index_flashcards_on_language_id"
    t.index ["user_id", "language_id", "next_action_date"], name: "idx_on_user_id_language_id_next_action_date_3e868c1759"
    t.index ["user_id"], name: "index_flashcards_on_user_id"
  end

  create_table "inflections", force: :cascade do |t|
    t.bigint "language_id", null: false
    t.string "form", null: false
    t.bigint "lemma_id", null: false
    t.string "source", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id", "form", "lemma_id"], name: "index_inflections_on_language_id_and_form_and_lemma_id", unique: true
    t.index ["lemma_id"], name: "index_inflections_on_lemma_id"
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
    t.string "text", null: false
    t.string "key", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id", "key"], name: "index_lemmas_on_language_id_and_key", unique: true
    t.index ["language_id"], name: "index_lemmas_on_language_id"
  end

  create_table "revoked_tokens", force: :cascade do |t|
    t.string "jti", null: false
    t.datetime "exp"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jti"], name: "index_revoked_tokens_on_jti", unique: true
  end

  create_table "sense_examples", force: :cascade do |t|
    t.bigint "sense_id", null: false
    t.bigint "user_id", null: false
    t.bigint "ai_response_id"
    t.text "sentence"
    t.string "context_url"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "contextual_meaning"
    t.text "contextual_meaning_native"
    t.bigint "native_language_id"
    t.index ["ai_response_id"], name: "index_sense_examples_on_ai_response_id"
    t.index ["native_language_id"], name: "index_sense_examples_on_native_language_id"
    t.index ["sense_id"], name: "index_sense_examples_on_sense_id"
    t.index ["user_id"], name: "index_sense_examples_on_user_id"
  end

  create_table "sense_translations", force: :cascade do |t|
    t.bigint "sense_id", null: false
    t.bigint "native_language_id"
    t.jsonb "data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["native_language_id"], name: "index_sense_translations_on_native_language_id"
    t.index ["sense_id", "native_language_id"], name: "index_sense_translations_on_sense_id_and_native_language_id", unique: true
  end

  create_table "senses", force: :cascade do |t|
    t.bigint "language_id", null: false
    t.jsonb "data", default: {}, null: false
    t.integer "sense_examples_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "lemma_id", null: false
    t.bigint "merged_into_id"
    t.datetime "merged_at"
    t.jsonb "merge_meta"
    t.index ["language_id"], name: "index_senses_on_language_id"
    t.index ["lemma_id"], name: "index_senses_on_lemma_id"
    t.index ["merged_into_id"], name: "index_senses_on_merged_into_id"
  end

  create_table "user_languages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "language_id", null: false
    t.boolean "native", default: false, null: false
    t.boolean "active", default: false, null: false
    t.integer "fluency_level"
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
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "ai_responses", "captured_terms"
  add_foreign_key "captured_terms", "languages"
  add_foreign_key "captured_terms", "senses", on_delete: :nullify
  add_foreign_key "captured_terms", "users"
  add_foreign_key "flashcard_repetitions", "flashcards", on_delete: :cascade
  add_foreign_key "flashcards", "captured_terms", on_delete: :nullify
  add_foreign_key "flashcards", "languages"
  add_foreign_key "flashcards", "users"
  add_foreign_key "inflections", "languages"
  add_foreign_key "inflections", "lemmas", on_delete: :cascade
  add_foreign_key "lemmas", "languages"
  add_foreign_key "sense_examples", "ai_responses", on_delete: :nullify
  add_foreign_key "sense_examples", "languages", column: "native_language_id"
  add_foreign_key "sense_examples", "senses", on_delete: :cascade
  add_foreign_key "sense_examples", "users", on_delete: :cascade
  add_foreign_key "sense_translations", "languages", column: "native_language_id"
  add_foreign_key "sense_translations", "senses", on_delete: :cascade
  add_foreign_key "senses", "languages"
  add_foreign_key "senses", "lemmas"
  add_foreign_key "senses", "senses", column: "merged_into_id"
  add_foreign_key "user_languages", "languages"
  add_foreign_key "user_languages", "users"
end
