require "rails_helper"
require "rake"

# bin/rails senses:correct y senses:undo: sin APPLY=1 no escriben; con él, todas o ninguna.
RSpec.describe "senses:correct y senses:undo" do
  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("senses:correct") }

  let(:english) { create(:language, :inglés) }
  let(:senses) { %w[banco sol].map { |word| create(:sense, text: word, native: english, data: data("vieja"), translation: translation("old")) } }

  def data(sign)
    { "short_gloss" => { "disambiguator" => sign }, "meaning" => { "target_language_version" => { "primary_meaning" => sign, "example_sentences" => [] } } }
  end

  def translation(gloss) = { "gloss_translation" => gloss, "primary_meaning" => gloss, "example_translations" => [] }

  def run(task, **env)
    env.each { |key, value| stub_const("ENV", ENV.to_h.merge(key.to_s => value.to_s)) }
    Rake::Task[task].tap(&:reenable).invoke
  end

  def correct(digests, encounters: {}, **env)
    rows = senses.zip(digests).map do |sense, digest|
      { "sense" => sense.id, "lemma" => sense.lemma_text, "digest" => digest, "reason" => "mala", "data" => data("nueva"), "translations" => { "en" => translation("new") }, "encounters" => encounters[sense.id] }.compact
    end
    file = Tempfile.new([ "corrections", ".yml" ]).tap { |f| f.write(rows.to_yaml) && f.flush }
    run("senses:correct", FILE: file.path, **env)
  end

  def signs = senses.map { |sense| sense.reload.data.dig("short_gloss", "disambiguator") }

  it "enseña antes / después sin escribir; con APPLY=1 publica, y se deshace" do
    digests = senses.map { |sense| SenseCorrection.digest(sense) }
    expect { correct(digests) }.to output(/- "vieja"\n +\+ "nueva".*Nada escrito/m).to_stdout
    expect(signs).to eq(%w[vieja vieja])

    expect { correct(digests, APPLY: 1) }.to output(/PUBLICADA/).to_stdout
    expect(signs).to eq(%w[nueva nueva])

    revision = SenseRevision.order(:id).first
    expect { run("senses:undo", REVISION: revision.id, APPLY: 1, REASON: "x") }.to output(/DESHECHA/).to_stdout
    expect(signs).to eq(%w[vieja nueva])
  end

  it "enseña también lo que cambia de un encuentro, al publicar y al deshacer" do
    response = AiResponse.create!(user: create(:user), native_language: english, meta: { "sense_id" => senses.first.id, "context_sentence" => "Me senté." },
                                  response_json: { "form_translation" => "bad", "meaning" => {} })
    digests = senses.map { |sense| SenseCorrection.digest(sense) }
    encounters = { senses.first.id => { response.id => { "form_translation" => "good" } } }
    expect { correct(digests, encounters: encounters) }
      .to output(/búsqueda #{response.id} · "Me senté\."\n +form_translation\n +- "bad"\n +\+ "good".*Nada escrito/m).to_stdout
    expect(response.reload.corrections).to be_empty

    expect { correct(digests, encounters: encounters, APPLY: 1) }.to output(/PUBLICADA/).to_stdout
    expect { run("senses:undo", REVISION: SenseRevision.order(:id).first.id, APPLY: 0) }.to output(/- "good"\n +\+ "bad"/).to_stdout
  end

  it "si una no se puede publicar, no se publica ninguna" do
    digests = [ SenseCorrection.digest(senses.first), "otro" ]
    expect { expect { correct(digests, APPLY: 1) }.to raise_error(SystemExit) }.to output.to_stdout.and output(/NO SE PUBLICA NADA/).to_stderr
    expect(signs).to eq(%w[vieja vieja])
    expect(SenseRevision.count).to eq(0)
  end
end
