require "rails_helper"

RSpec.describe AiText do
  # lo que devolvió JSON.parse en "give away" (2026-10-31): el modelo escapó dos veces
  it "decodes literal \\u escapes, including emoji surrogate pairs" do
    expect(described_class.repair('Es la opci\u00f3n m\u00e1s neutral')).to eq("Es la opción más neutral")
    expect(described_class.repair('ok \ud83d\ude00')).to eq("ok 😀")
  end

  it "unescapes quotes and marks a string cut at a trailing backslash" do
    expect(described_class.repair('dijo \"hola\"')).to eq('dijo "hola"')
    expect(described_class.repair('M\u00e1s coloquial. De golpe: \\')).to eq("Más coloquial. De golpe:…")
  end

  it "walks hashes and arrays and leaves clean text alone" do
    data = { "options" => [ { "note" => 'situaci\u00f3n' } ], "band" => 3, "gloss" => "más" }
    expect(described_class.garbled?(data)).to be true
    expect(described_class.repair(data)).to eq("options" => [ { "note" => "situación" } ], "band" => 3, "gloss" => "más")
    expect(described_class.garbled?(described_class.repair(data))).to be false
    expect(described_class.repair("C:\\ruta normal")).to eq("C:\\ruta normal")
  end

  describe "log" do
    it "deja en el log cada texto que cambió, tal como llegó, sin la selección de la página" do
      allow(Rails.logger).to receive(:info)
      data = { "analyzed_unit" => "estĆ”", "meaning" => [ { "native_language_version" => "MĆ”s fácil" } ], "lemma" => "atroz" }
      described_class.repair(data, languages: %w[Español Inglés], log: "AiDictionary")
      expect(Rails.logger).to have_received(:info).once
        .with(%([ai-text] AiDictionary: meaning.0.native_language_version: "MĆ”s fácil" → "Más fácil"))
    end

    it "no escribe nada si no cambió nada o sin log:" do
      allow(Rails.logger).to receive(:info)
      described_class.repair({ "meaning" => "sano" }, languages: %w[Español], log: "AiDictionary")
      described_class.repair("mĆ”s", languages: %w[Español])
      expect(Rails.logger).not_to have_received(:info)
    end
  end

  describe "acentos rotos" do
    let(:es_en) { %w[Español Inglés] }

    # tal como quedaron en prod (respuestas 7 a 209, 2026-12-25) y en la prueba del mismo día
    it "arregla los vistos en español, venga cada uno del alfabeto que venga" do
      { "mÃĄquina" => "máquina", "MĂĄs" => "Más", "anotÃĐ" => "anoté", "telĂŠfono" => "teléfono", "telĂ©fono" => "teléfono",
        "versiÃŗn" => "versión", "reuniÃģn" => "reunión", "echĂł" => "echó", "comĂşn" => "común", "Ãștil" => "útil",
        "pequeÃąa" => "pequeña", "aĂąo" => "año", "Ăšsalo" => "Úsalo", "Ă‰l" => "Él", "ÂżPuedo" => "¿Puedo",
        "aquĂ\u00AD" => "aquí", "energÃ\u00ADa" => "energía", "DeberÃas" => "Deberías", "pelÃcula" => "película",
        "bÃosquedas" => "búsquedas", "nºmero" => "número",
        # alfabeto báltico, en «atroz» (2026-12-27)
        "mĆ”s" => "más", "TambiĆ©n" => "También", "pĆ©sima" => "pésima", "comķn" => "común", "versiĆ³n" => "versión",
        "aĆ±o" => "año", "ĀæPuedo" => "¿Puedo", "Ā”Hola" => "¡Hola",
        # á al final de palabra y Ñ de Windows-1257 (revisión de coco#135)
        "estĆ”" => "está", "serĆ” así" => "será así", "mamĆ”." => "mamá.", "ESPAĆ‘OL" => "ESPAÑOL", "AĆ‘O" => "AÑO" }.each do |broken, whole|
        expect(described_class.garbled?(broken)).to be(true), broken
        expect(described_class.repair(broken, languages: es_en)).to eq(whole)
      end
    end

    it "deja roto y marcado lo que puede ser más de una letra" do
      { "crÃŠpe" => %w[Francés Español], "oĂš" => %w[Francés Inglés], "Ãšnico" => es_en, "rÃo" => es_en, "ÃL dio" => es_en, "compaºia" => es_en,
        "dÃa" => %w[Español Francés], "mÃĄquina" => [], "telĂŠfono" => [ "Klingon" ], "slikķa" => es_en }.each do |broken, languages|
        expect(described_class.repair(broken, languages: languages)).to eq(broken)
        expect(described_class.garbled?(broken)).to be(true), broken
      end
    end

    it "usa los idiomas de la respuesta y las letras de al lado" do
      expect(described_class.repair("trÃ¨s", languages: %w[Francés Inglés])).to eq("très")
      expect(described_class.repair("ÃšLTIMO", languages: es_en)).to eq("ÚLTIMO")
      expect(described_class.repair("segÃšn", languages: es_en)).to eq("según")
    end

    # ida y vuelta: cada letra de cada idioma, rota con cada alfabeto, sale bien o sale igual; nunca otra letra
    it "nunca cambia una letra por otra" do
      wrong = described_class::LETTERS.keys.repeated_combination(2).flat_map do |codes|
        languages = codes.uniq.map { |code| Language::OFFERED.fetch(code) }
        described_class.letters_for(languages).chars.uniq.product(described_class::ALPHABETS.values.flatten.uniq).flat_map do |letter, alphabet|
          broken = letter.b.force_encoding(alphabet).encode("UTF-8")
          inside = letter.match?(/[[:upper:]]/) ? "CASI#{broken}N" : "casi#{broken}n"
          [ inside, "#{broken}nico", broken ].filter_map do |text|
            result = described_class.repair(text, languages: languages)
            [ codes, alphabet, text, result ] unless [ text, text.sub(broken, letter) ].include?(result)
          end
        rescue Encoding::UndefinedConversionError
          []
        end
      end
      expect(wrong).to eq([])
    end

    # la ida y vuelta de arriba deja pasar lo que se queda sin arreglar; en español con el báltico no se escapa nada
    it "arregla cada letra del español rota en el báltico, dentro y al final de la palabra" do
      missed = described_class.letters_for(es_en).chars.product(%w[ISO-8859-13 Windows-1257]).flat_map do |letter, alphabet|
        broken = letter.b.force_encoding(alphabet).encode("UTF-8")
        texts = letter.match?(/[[:upper:]]/) ? [ "CASI#{broken}N" ] : [ "casi#{broken}n", "casi#{broken}" ]
        texts.filter_map { |text| [ alphabet, text ] unless described_class.repair(text, languages: es_en) == text.sub(broken, letter) }
      rescue Encoding::UndefinedConversionError
        []
      end
      expect(missed).to eq([])
    end

    it "no toca texto sano, tampoco cuando habla de las letras" do
      [ "¿Qué pequeño año común, Él?", "n.º 3, nº 4, los nºs, 1ª", "NÃO, SÃO PAULO, MÃE, não, irmã", "Âge, âme, château, À côté, garçon",
        "Übung, größer", "perché, città, È vero", "«hola»", "A letra «Ã» é nasal.", "A letra “Ã” é nasal.", "A letra 'Ã', a letra Ã.",
        "Le mot «Â» se prononce...", "Le mot « Â » se prononce", "la lettre «\u00A0Â\u00A0»", "“Â”, ‘Ã’, ‹Ă›, Ã–Õ, Ã · Õ, Ã·Õ, (Ã)", "La letra Ñ y la Ã",
        "Ăștia, Ăştia, CĂRȚI", "Ćevapi, Ćuprija, Ādažu", "La letra “Ć”, la «Ā»", "“KOVAČEVIĆ”, ‘Ć’" ].each do |text|
        Language::OFFERED.each_value do |language|
          expect(described_class.repair(text, languages: [ language, "Español" ])).to eq(text)
        end
        expect(described_class.garbled?(text)).to be(false), text
      end
    end
  end
end
