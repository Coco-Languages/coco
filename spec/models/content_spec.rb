require "rails_helper"

# Un contenido de Consumir: piezas tocables, oraciones por número (revisión de Michael a coco#90), y
# compartible: cada persona lo tiene en su biblioteca por UserContent (Michael, 23/12/2026).
RSpec.describe Content do
  let(:user) { create(:user) }
  let(:language) { create(:language, :español) }

  def text(body) = Content.new(language: language, body: body)

  it "las piezas de cada párrafo vuelven a armar la línea entera, también lo que no cae en una oración" do
    body = "…y ahora qué? Nada.\n«¡Vamos!», dijo… — y se fue\n  ...  "
    t = text(body)
    t.validate # normalizes quita los espacios de los bordes del texto entero
    t.paragraphs.zip(t.body.split(/\r?\n/)).each do |pieces, line|
      expect(pieces.map { |_, piece, _| piece }.join).to eq(line)
    end
    expect(t.paragraphs.first.first).to eq([ :gap, "…", nil ]) # el "…" del principio no se pierde
  end

  it "cada palabra lleva el número de su oración, y #sentence la devuelve" do
    t = text("¿Corriste ayer? Sí, corrí mucho.\nY hoy descanso.")
    words = t.paragraphs.flatten(1).select { |kind, _, _| kind == :word }
    expect(words.map { |_, word, index| [ word, index ] }.first(3)).to eq([ [ "Corriste", 0 ], [ "ayer", 0 ], [ "Sí", 1 ] ])
    expect(t.sentence(0)).to eq("¿Corriste ayer?")
    expect(t.sentence("2")).to eq("Y hoy descanso.")
    expect(t.sentence(3)).to be_nil
    expect(t.sentence(-1)).to be_nil
    expect(t.sentence("x")).to be_nil
  end

  it "el output de uno puede ser el input de otro: un solo texto, una fila por persona" do
    lyrics = create(:content, user: user, kind: "output", language: language, body: "Mi canción.")
    jake = create(:user)
    lyrics.user_contents.create!(user: jake, kind: "input")

    expect(user.contents).to eq([ lyrics ])
    expect(jake.contents).to eq([ lyrics ])
    expect(lyrics.user_contents.pluck(:kind)).to contain_exactly("output", "input")
    expect { lyrics.user_contents.create!(user: jake, kind: "input") }.to raise_error(ActiveRecord::RecordInvalid) # una vez por persona
  end

  it "se borra cuando ya no está en la biblioteca de nadie; si otro lo tiene, se queda sin quien lo subió" do
    jake = create(:user)
    shared = create(:content, user: user, language: language, body: "Compartido.")
    shared.user_contents.create!(user: jake, kind: "input")
    mine = create(:content, user: user, language: language, body: "Solo mío.")
    other = create(:user)
    term = CapturedTerm.create!(user: other, language: language, term: "hola")
    response = term.ai_responses.create!(response_json: {}, meta: {}, content: mine)

    expect { user.destroy }.to change(Content, :count).by(-1).and change(UserContent, :count).by(-2)
    expect(response.reload.content_id).to be_nil
    expect(shared.reload.added_by_id).to be_nil
    expect(jake.contents).to eq([ shared ])

    expect { jake.user_contents.sole.destroy }.to change(Content, :count).by(-1)
  end

  # las tarjetas de Consumir (contents/_card; Michael, 24/12/2026)
  it "sin título propio no parte el texto en título y subtítulo; calcula el tiempo de lectura" do
    language = create(:language, :español)
    pasted = Content.create!(language: language, body: "Después vuelvo a mi cubil, preparo café y me pongo a leer sin prisa.")
    expect(pasted.title).to eq("Después vuelvo a mi cubil, preparo…")
    expect(pasted).to be_untitled
    expect(pasted.display_title).to be_nil
    expect(pasted.excerpt).to eq("Después vuelvo a mi cubil, preparo café y me pongo a leer sin prisa.")

    titled = Content.create!(language: language, title: "Mi canción", body: (%w[hola] * 250).join(" "))
    expect(titled).not_to be_untitled
    expect(titled.display_title).to eq("Mi canción")
    expect(titled.reading_minutes).to eq(3) # 250 palabras a 120 por minuto
    expect(Content.for_cards.find(titled.id).reading_minutes).to eq(3) # sin traer el texto entero
    expect(Content.for_cards.find(titled.id).body.size).to eq(600)
  end
end
