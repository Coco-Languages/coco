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

  describe "load balancer (.balanced_days)" do
    it "manda la carta al día vacío del rango" do
      cargados = { 8 => 30, 9 => 30, 11 => 30, 12 => 30 } # 10 días → rango 8..12
      expect(20.times.map { Fsrs.balanced_days(10, cargados) }.uniq).to eq([ 10 ])
    end

    it "evita el día de una hermana aunque esté menos cargado" do
      cargas = { 8 => 5, 9 => 5, 10 => 1, 11 => 5, 12 => 5 }
      dias = 200.times.map { Fsrs.balanced_days(10, cargas, [ 10 ]) }
      expect(dias).not_to include(10)
    end

    it "no balancea intervalos largos ni cortos" do
      expect(Fsrs.balanced_days(120, {})).to be_nil
      expect(Fsrs.balanced_days(2, {})).to be_nil
    end
  end
end
