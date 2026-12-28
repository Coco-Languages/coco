require "rails_helper"

# Dos «Añadir al mazo» a la vez (CaptureSearch.from_shared) dejan una sola entrada y una sola respuesta.
# Sin transacción de test: hacen falta dos conexiones de verdad, una esperando el lock de la otra.
RSpec.describe "Guardar dos veces a la vez una definición compartida" do
  self.use_transactional_tests = false

  let(:data) { AiDictionary.test_data("banco") }
  let(:es) { create(:language, :español) }
  let(:en) { create(:language, :inglés) }
  let!(:friend) do
    create(:user).tap do |user|
      user.user_languages.create!(native: true, language: en)
      user.user_languages.create!(active: true, native: false, language: es)
    end
  end
  let!(:sharer) { create(:user) }
  let!(:shared) do
    SharedDefinition.create!(user: sharer, word: "banco", context: "Me senté en el banco", language: es,
                             native_language: en, response_json: data, summary: {})
  end

  after do
    SharedDefinition.delete_all
    friend.destroy!
    sharer.destroy!
    AiResponse.delete_all
    [ UserLanguage, Language ].each(&:delete_all)
  end

  def save = CaptureSearch.from_shared(shared, user_language: friend.user_languages.find_by!(active: true))

  it "el segundo espera al primero y reusa lo suyo" do
    second = nil
    ApplicationRecord.transaction do
      save
      second = Thread.new { ActiveRecord::Base.connection_pool.with_connection { save } }
      waiting = "SELECT count(*) FROM pg_locks WHERE NOT granted AND pid <> pg_backend_pid()"
      Timeout.timeout(5) do
        until ActiveRecord::Base.connection.uncached { ActiveRecord::Base.connection.select_value(waiting) }.positive?
          second.alive? ? sleep(0.01) : raise("terminó sin esperar")
        end
      end
    end
    second.value
    expect([ friend.captured_terms.count, AiResponse.where(user_id: friend.id).count ]).to eq([ 1, 1 ])
  end
end
