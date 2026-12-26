require "rails_helper"

# Una nota que se guarda justo mientras dos entradas se juntan no se pierde (Sense#merge_into!, SenseRejection).
# Sin transacción de test: hacen falta dos conexiones de verdad, una esperando el lock de la otra.
RSpec.describe "Notas a la vez que se juntan dos entradas" do
  self.use_transactional_tests = false

  let(:data) { AiDictionary.test_data("banco") }
  let(:es) { create(:language, :español) }
  let(:en) { create(:language, :inglés) }
  let(:user) do
    create(:user).tap do |user|
      user.user_languages.create!(native: true, language: en)
      user.user_languages.create!(active: true, native: false, language: es)
    end
  end

  # la vieja, la que queda (en una fusión), con el id más alto: el orden de los locks no depende de cuál gana
  let!(:newer) { entry("nota nueva", 1.day.ago) }
  let!(:older) { entry("nota vieja", 5.days.ago) }

  after do
    user.destroy!
    SenseExample.delete_all
    AiResponse.delete_all
    Sense.update_all(merged_into_id: nil)
    [ SenseTranslation, Sense, Inflection, Lemma, UserLanguage, Language ].each(&:delete_all)
  end

  def entry(note, created_at)
    sense = create(:sense, text: "banco", native: en, data: Sense.target_part(data), translation: Sense.native_part(data))
    user.active_language.captured_terms.create!(term: "banco", sense: sense, note: note, created_at: created_at).tap do |term|
      term.ai_responses.create!(response_json: data, native_language: en,
                                meta: { "sense_id" => sense.id, "reused_sense" => true, "searched_term" => "banco", "context_sentence" => note })
    end
  end

  def in_thread(&work)
    Thread.new { ActiveRecord::Base.connection_pool.with_connection { work.call } }.tap { |thread| thread.report_on_exception = false }
  end

  # hasta que la otra conexión esté esperando un lock (en pg_locks: pg_stat_activity se congela en una transacción)
  def wait_until_blocked(thread)
    waiting = "SELECT count(*) FROM pg_locks WHERE NOT granted AND pid <> pg_backend_pid()"
    Timeout.timeout(5) do
      until ActiveRecord::Base.connection.uncached { ActiveRecord::Base.connection.select_value(waiting) }.positive?
        thread.alive? ? sleep(0.01) : raise("terminó sin esperar: #{thread.value.inspect}")
      end
    end
  end

  # Edita la nota de `term` y, antes de confirmarla, arranca lo otro, que tiene que esperarla
  def edit_while(term, &work)
    other = nil
    CapturedTerm.transaction do
      CapturedTerm.find(term.id).edit_note!("editada", was: term.note)
      other = in_thread(&work)
      wait_until_blocked(other)
    end
    other.value
  end

  def merge = Sense.find(newer.sense_id).merge_into!(Sense.find(older.sense_id))

  describe "una fusión" do
    it "conserva la nota recién editada, en la que queda" do
      edit_while(older) { merge }
      expect(user.captured_terms.sole).to have_attributes(id: older.id, note: "editada\n\nnota nueva")
    end

    it "también en la que desaparece" do
      edit_while(newer) { merge }
      expect(user.captured_terms.sole).to have_attributes(id: older.id, note: "nota vieja\n\neditada")
    end

    it "una edición que llega durante la fusión termina en la que queda" do
      edit = nil
      CapturedTerm.transaction do
        merge
        edit = in_thread { CapturedTerm.find(newer.id).edit_note!("editada", was: "nota nueva") }
        wait_until_blocked(edit)
      end
      expect(edit.value.id).to eq(older.id)
      expect(older.reload.note).to eq("nota vieja\n\nnota nueva\n\neditada")
    end

    it "bloquea por id, sin importar cuál queda" do
      merging = nil
      CapturedTerm.transaction do
        CapturedTerm.lock.find(newer.id) # el id más bajo
        merging = in_thread { merge }
        wait_until_blocked(merging)
        # todavía no tiene el otro: si lo tuviera, esto fallaría en vez de esperar
        expect { CapturedTerm.lock("FOR UPDATE NOWAIT").find(older.id) }.not_to raise_error
      end
      merging.value
      expect(user.captured_terms.sole.id).to eq(older.id)
    end
  end

  describe "un «¿No es este sentido?»" do
    # la respuesta nueva cae en `fresh`, una entrada que ya tenías; `wrong` desaparece
    def reject(wrong, fresh, &during_ai)
      again = fresh.ai_responses.create!(response_json: data, native_language: en, meta: { "sense_id" => fresh.sense_id })
      allow(SenseRejection).to receive(:search_again) do
        during_ai&.call
        CaptureSearch::Result.new(fresh, data, again)
      end
      -> { SenseRejection.call(term: CapturedTerm.find(wrong.id), user_language: user.active_language, native_language: en) }
    end

    it "conserva la nota recién editada, en la entrada nueva" do
      edit_while(older, &reject(newer, older))
      expect(user.captured_terms.sole).to have_attributes(id: older.id, note: "editada\n\nnota nueva")
    end

    it "también en la que desaparece" do
      edit_while(older, &reject(older, newer))
      expect(user.captured_terms.sole).to have_attributes(id: newer.id, note: "nota nueva\n\neditada")
    end

    it "si una fusión mueve la búsqueda justo antes, limpia en la entrada donde quedó" do
      rejected = newer.searches.sole.id
      claimed, merged = Queue.new, Queue.new
      rejecting = in_thread(&reject(newer, older) { claimed << true; merged.pop })
      claimed.pop
      CapturedTerm.transaction do
        merge # sin confirmar: la limpieza todavía ve la búsqueda en su entrada de antes
        merged << true
        wait_until_blocked(rejecting)
      end
      rejecting.value
      expect(user.captured_terms.sole).to have_attributes(id: older.id, note: "nota vieja\n\nnota nueva")
      expect(AiResponse.where(id: rejected)).to be_empty
      expect(older.reload.searches.size).to eq(2)
    end
  end
end
