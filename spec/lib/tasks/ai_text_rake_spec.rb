require "rails_helper"
require "rake"

RSpec.describe "ai_text:repair" do
  before { Rails.application.load_tasks unless Rake::Task.task_defined?("ai_text:repair") }

  let(:es) { Language.for_code!("es") }
  let(:en) { Language.for_code!("en") }
  let(:user) { create(:user) }
  let(:response) do
    AiResponse.create!(user: user, language: en, native_language: es, meta: { "context_sentence" => "La mÃĄquina" },
                       response_json: { "analyzed_unit" => "mÃĄquina", "short_gloss" => { "translation" => "mÃĄquina" },
                                        "examples" => [ { "translation" => "rÃo" }, { "translation" => "aĂąo" } ] })
  end
  let(:report) { Report.create!(user: user, source: "term", note: "sale mÃĄquina", snapshot: { "gloss" => "mÃĄquina" }) }

  def run
    Rake::Task["ai_text:repair"].reenable
    expect { Rake::Task["ai_text:repair"].invoke }.to output(/translation\n  antes:   mÃĄquina\n  después: máquina/).to_stdout
  end

  it "sin APPLY muestra antes → después y no escribe" do
    expect { run }.not_to(change { [ response.reload.response_json, report.reload.snapshot ] })
  end

  it "con APPLY=1 escribe solo el texto de la IA: ni lo del usuario, ni los reportes, ni lo ambiguo" do
    response && report
    stub_const("ENV", ENV.to_h.merge("APPLY" => "1"))
    run
    expect(response.reload.response_json).to eq("analyzed_unit" => "mÃĄquina", "short_gloss" => { "translation" => "máquina" },
                                                "examples" => [ { "translation" => "rÃo" }, { "translation" => "año" } ])
    expect(response.meta["context_sentence"]).to eq("La mÃĄquina")
    expect([ report.reload.note, report.snapshot ]).to eq([ "sale mÃĄquina", { "gloss" => "mÃĄquina" } ])
  end
end
