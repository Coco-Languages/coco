require "rails_helper"

RSpec.describe Fsrs do
  # Historial de referencia calculado con py-fsrs 6.3.2 (Scheduler(enable_fuzzing=False)):
  # [nota, estado, step, stability, difficulty, cuándo vuelve]
  it "da los mismos números que py-fsrs" do
    expected = [
      [3, :learning, 1, 2.3065, 2.1181, "2026-01-01T12:10:00Z"],
      [3, :review, nil, 2.3065, 2.1112, "2026-01-03T12:10:00Z"],
      [3, :review, nil, 10.971, 2.1043, "2026-01-14T12:10:00Z"],
      [1, :relearning, 0, 1.539, 7.39, "2026-01-14T12:20:00Z"],
      [3, :review, nil, 1.5718, 7.3778, "2026-01-16T12:20:00Z"],
      [3, :review, nil, 4.9348, 7.3657, "2026-01-21T12:20:00Z"],
      [4, :review, nil, 18.9363, 6.4706, "2026-02-09T12:20:00Z"]
    ]
    card = Fsrs.new_card
    now = Time.utc(2026, 1, 1, 12)
    expected.each do |rating, state, step, stability, difficulty, due|
      result = Fsrs.review(card, rating, now, fuzz: false)
      card = result.card
      expect([card.state, card.step]).to eq([state, step])
      expect(card.stability).to be_within(1e-4).of(stability)
      expect(card.difficulty).to be_within(1e-4).of(difficulty)
      expect(result.due).to eq(Time.zone.parse(due))
      now = result.due
    end
  end

  it "una carta nueva: Mal 1 min, Regular 5,5 min, Bien 10 min, Fácil gradúa" do
    now = Time.current
    delays = (1..4).map { |rating| Fsrs.review(Fsrs.new_card, rating, now, fuzz: false).due - now }
    expect(delays).to eq([1.minute, 5.5.minutes, 10.minutes, 8.days])
  end

  it "acertar tarde sube más la estabilidad que acertar a tiempo" do
    card = Fsrs::Card.new(state: :review, stability: 10.0, difficulty: 5.0, last_review: 10.days.ago)
    a_tiempo = Fsrs.review(card, 3, Time.current, fuzz: false).card.stability
    tarde = Fsrs.review(card.dup.tap { |c| c.last_review = 30.days.ago }, 3, Time.current, fuzz: false).card.stability
    expect(tarde).to be > a_tiempo
  end

  it "el fuzz mueve el intervalo unos días, nunca a menos de 2" do
    card = Fsrs::Card.new(state: :review, stability: 30.0, difficulty: 5.0, last_review: 30.days.ago)
    now = Time.current
    sin_fuzz = Fsrs.review(card, 3, now, fuzz: false).interval
    con_fuzz = 50.times.map { Fsrs.review(card, 3, now).interval }
    expect(con_fuzz.uniq.size).to be > 1
    expect(con_fuzz).to all(be_within(sin_fuzz * 0.1 + 1).of(sin_fuzz))
  end

  it "el día de estudio empieza a las 4 am: la 1 am todavía es el día anterior" do
    lunes_noche = Time.zone.parse("2026-01-05 22:00")
    expect(Fsrs.study_date(Time.zone.parse("2026-01-06 01:00"))).to eq(Date.new(2026, 1, 5))
    expect(Fsrs.elapsed_days(lunes_noche, Time.zone.parse("2026-01-06 02:00"))).to eq(0)
    expect(Fsrs.elapsed_days(lunes_noche, Time.zone.parse("2026-01-06 05:00"))).to eq(1)
    expect(Fsrs.day_start(Time.zone.parse("2026-01-06 02:00"))).to eq(Time.zone.parse("2026-01-05 04:00"))
  end

  describe "load balancer (.balanced_days)" do
    it "manda la carta al día vacío del rango" do
      cargados = { 8 => 30, 9 => 30, 11 => 30, 12 => 30 } # 10 días → rango 8..12
      expect(20.times.map { Fsrs.balanced_days(10, cargados) }.uniq).to eq([ 10 ])
    end

    it "evita el día de una hermana aunque esté menos cargado" do
      cargas = { 8 => 5, 9 => 5, 10 => 1, 11 => 5, 12 => 5 }
      # el día de la hermana pesa ~1e-9 (no 0, como en Anki): ~0.4% de que salga en 200 tiradas,
      # así que la semilla fija evita que CI falle al azar (6/12)
      srand(1234)
      dias = 200.times.map { Fsrs.balanced_days(10, cargas, [ 10 ]) }
      expect(dias).not_to include(10)
    end

    it "no balancea intervalos largos ni cortos" do
      expect(Fsrs.balanced_days(120, {})).to be_nil
      expect(Fsrs.balanced_days(2, {})).to be_nil
    end
  end

  # 480 repasos de py-fsrs 6.3.2 (40 historias al azar, ver spec/fixtures/fsrs/generate.py).
  # Si tocas la matemática, esto tiene que seguir cuadrando.
  it "cuadra con py-fsrs en 480 repasos al azar" do
    histories = JSON.parse(Rails.root.join("spec/fixtures/fsrs/py_fsrs_histories.json").read)
    reviews = 0
    histories.each do |history|
      card = Fsrs.new_card
      history.each do |r|
        result = Fsrs.review(card, r["rating"], Time.zone.parse(r["at"]), fuzz: false, ordered: false)
        card = result.card
        reviews += 1
        expect([ card.state.to_s, card.step ]).to eq([ r["state"], r["step"] ])
        expect(card.stability).to be_within(1e-5).of(r["stability"])
        expect(card.difficulty).to be_within(1e-5).of(r["difficulty"])
        expect(result.due).to be_within(1.second).of(Time.zone.parse(r["due"]))
      end
    end
    expect(reviews).to eq(480)
  end

  # Diferencia a propósito con py-fsrs (como Anki): cada botón al menos un día más que el anterior.
  # El caso real: "dejar mal parado", S 1,43, D 9,1, repasada a tiempo un día después daba
  # Regular 2 días y Bien 2 días.
  it "ordena los botones: Regular ≤ Bien < Fácil, al menos un día de diferencia" do
    now = Time.zone.parse("2026-12-18 20:22")
    card = Fsrs::Card.new(state: :review, step: nil, stability: 1.4317, difficulty: 9.0963, last_review: now - 1.day)
    sin_orden = (2..4).map { |rating| Fsrs.review(card, rating, now, fuzz: false, ordered: false).interval }
    expect(sin_orden[0]).to eq(sin_orden[1])

    hard, good, easy = (2..4).map { |rating| Fsrs.review(card, rating, now, fuzz: false).interval }
    expect(hard).to eq(sin_orden[0])
    expect(good).to be >= hard + 1
    expect(easy).to be >= good + 1
    # la memoria no cambia, solo el intervalo
    expect(Fsrs.review(card, 3, now, fuzz: false).card.stability)
      .to eq(Fsrs.review(card, 3, now, fuzz: false, ordered: false).card.stability)
  end

  it "no toca los pasos de aprendizaje en minutos" do
    now = Time.current
    con = (1..4).map { |rating| Fsrs.review(Fsrs.new_card, rating, now, fuzz: false).due }
    sin = (1..4).map { |rating| Fsrs.review(Fsrs.new_card, rating, now, fuzz: false, ordered: false).due }
    expect(con).to eq(sin)
  end

  # La única diferencia a propósito con py-fsrs: días de calendario, no de 24 h. Una carta de
  # "mañana" repasada mañana a primera hora cuenta como un día, no como "el mismo día".
  it "cuenta días de calendario, no periodos de 24 h" do
    card = Fsrs::Card.new(state: :review, stability: 1.0, difficulty: 5.0,
                          last_review: Time.zone.parse("2026-01-01 22:00"))
    next_morning = Time.zone.parse("2026-01-02 08:00") # 10 h después
    same_evening = Time.zone.parse("2026-01-01 23:00")

    expect(Fsrs.elapsed_days(card.last_review, next_morning)).to eq(1)
    otro_dia = Fsrs.review(card, 3, next_morning, fuzz: false).card.stability
    mismo_dia = Fsrs.review(card, 3, same_evening, fuzz: false).card.stability
    expect(otro_dia).to be > mismo_dia # fórmula de largo plazo vs. la de corto plazo
  end
end
