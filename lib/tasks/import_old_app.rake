# Una sola vez, al pasar de la app vieja (cocomio-languages) a esta: copia usuarios, idiomas y
# todo lo de la V1 (capturas, respuestas de la IA, cartas y su historial), conservando los ids.
#
#   OLD_DATABASE_URL=postgres://... bin/rails import:old_app
#
# Los ids se conservan para que nada se desconecte: el UserLanguage de un idioma toma el id del
# LanguageRole viejo, así la extensión, que recuerda `language_role_id`, sigue en el mismo idioma.
# Las contraseñas pasan tal cual: el hash bcrypt de Devise es el mismo de has_secure_password.
namespace :import do
  desc "Copia los datos de la app vieja (OLD_DATABASE_URL) a esta base, que debe estar vacía"
  task old_app: :environment do
    abort "Esta base ya tiene usuarios: el import es solo para una base vacía." if User.exists?

    old = Class.new(ActiveRecord::Base) do
      self.abstract_class = true
      def self.name = "OldApp"
    end
    old.establish_connection(ENV.fetch("OLD_DATABASE_URL"))
    rows = ->(sql) { old.connection.select_all(sql).to_a }
    json = ->(value) { value.is_a?(String) ? JSON.parse(value) : (value || {}) }
    stamp = ->(row) { { created_at: row["created_at"] || Time.current, updated_at: row["updated_at"] || Time.current } }

    ActiveRecord::Base.transaction do
      users = rows.("SELECT id, email, encrypted_password, name, created_at, updated_at FROM users")
                  .reject { |u| u["encrypted_password"].blank? }
      User.insert_all!(users.map { |u| { id: u["id"], email: u["email"].downcase.strip, password_digest: u["encrypted_password"], name: u["name"] }.merge(stamp.(u)) }) if users.any?

      languages = rows.("SELECT id, name, unicode, created_at, updated_at FROM languages")
      Language.insert_all!(languages.map { |l| { id: l["id"], name: l["name"], code: l["unicode"] }.merge(stamp.(l)) }) if languages.any?

      # LanguageRole → UserLanguage. Un usuario puede tener varios roles del mismo idioma (alumno,
      # profesor): queda uno, el que no es de profesor. Los roles solo de profesor no se importan.
      user_ids = users.map { |u| u["id"] }.to_set
      roles = rows.("SELECT id, user_id, language_id, is_native, is_active, is_teacher, fluency_level, created_at, updated_at
                     FROM language_roles WHERE user_id IS NOT NULL AND language_id IS NOT NULL ORDER BY is_teacher, id")
                  .select { |r| user_ids.include?(r["user_id"]) }
      kept = roles.group_by { |r| [ r["user_id"], r["language_id"] ] }.values.filter_map do |same|
        main = same.find { |r| !r["is_teacher"] || r["is_native"] }
        next unless main

        { id: main["id"], user_id: main["user_id"], language_id: main["language_id"],
          native: same.any? { |r| r["is_native"] }, active: same.any? { |r| r["is_active"] } && same.none? { |r| r["is_native"] },
          fluency_level: same.filter_map { |r| r["fluency_level"] }.first }.merge(stamp.(main))
      end
      UserLanguage.insert_all!(kept) if kept.any?

      # Lo que colgaba de un rol pasa a colgar de su usuario + idioma
      owner = roles.to_h { |r| [ r["id"], { user_id: r["user_id"], language_id: r["language_id"] } ] }

      terms = rows.("SELECT * FROM captured_terms").filter_map do |t|
        next unless (o = owner[t["language_role_id"]])

        o.merge(id: t["id"], term: t["term"], translation: t["translation"], context: t["context"],
                context_url: t["context_url"], state: t["state"], priority_score: t["priority_score"],
                frequency_level: t["frequency_level"], transparency: t["transparency"]).merge(stamp.(t))
      end
      CapturedTerm.insert_all!(terms) if terms.any?
      term_ids = terms.map { |t| t[:id] }.to_set

      responses = rows.("SELECT * FROM ai_responses").select { |r| term_ids.include?(r["captured_term_id"]) }.map do |r|
        { id: r["id"], captured_term_id: r["captured_term_id"], question: r["question"],
          response_json: json.(r["response_json"]), meta: json.(r["meta"]) }.merge(stamp.(r))
      end
      AiResponse.insert_all!(responses) if responses.any?

      cards = rows.("SELECT * FROM flashcards").filter_map do |c|
        next unless (o = owner[c["language_role_id"]])

        o.merge(id: c["id"], captured_term_id: (c["captured_term_id"] if term_ids.include?(c["captured_term_id"])),
                card_type: c["card_type"], front: c["front"], back: c["back"], extra: json.(c["extra"]),
                next_action_date: c["next_action_date"], last_action_date: c["last_action_date"],
                repetition_streak: c["repetition_streak"], last_action_quality: c["last_action_quality"],
                interval: c["interval"], ease_factor: c["ease_factor"]).merge(stamp.(c))
      end
      Flashcard.insert_all!(cards) if cards.any?
      card_ids = cards.map { |c| c[:id] }.to_set

      reps = rows.("SELECT * FROM flashcard_repetitions").select { |r| card_ids.include?(r["flashcard_id"]) }.map do |r|
        { id: r["id"], flashcard_id: r["flashcard_id"], interval: r["interval"],
          quality: (Fsrs::SM2_TO_RATING.fetch(r["quality"]) if r["quality"]),
          ease: r["ease"], days_late: r["days_late"] }.merge(stamp.(r))
      end
      FlashcardRepetition.insert_all!(reps) if reps.any?

      # el mazo viejo era SM-2: la memoria FSRS de cada carta sale de reproducir su historial
      reps.select { |r| r[:quality] }.group_by { |r| r[:flashcard_id] }.each do |id, log|
        fsrs = Fsrs.replay(log.map { |r| [ r[:quality], Time.zone.parse(r[:created_at].to_s) ] }.sort_by(&:last))
        Flashcard.where(id: id).update_all(state: Flashcard.states.fetch(fsrs.state.to_s), step: fsrs.step,
                                           stability: fsrs.stability, difficulty: fsrs.difficulty,
                                           last_action_quality: log.last[:quality])
      end

      # con ids copiados a mano, las secuencias hay que adelantarlas
      [ User, Language, UserLanguage, CapturedTerm, AiResponse, Flashcard, FlashcardRepetition ].each do |model|
        ActiveRecord::Base.connection.reset_pk_sequence!(model.table_name)
      end

      puts "Importado: #{users.size} usuarios, #{languages.size} idiomas, #{kept.size} idiomas de usuario, " \
           "#{terms.size} capturas, #{responses.size} respuestas, #{cards.size} cartas, #{reps.size} repasos."
    end
  end
end
