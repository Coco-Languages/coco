require "rails_helper"

# El avance de hoy y la racha del inicio (Michael, 20/12/2026, coco-hq decisions.md).
RSpec.describe DailyActivity do
  let(:user) { create(:user) }
  let!(:spanish) { create(:user_language, :student, user: user, language: create(:language, :español)) }
  let(:now) { Time.zone.local(2026, 12, 17, 15, 0) } # jueves, 3 pm en Nueva York
  let(:activity) { described_class.new(user, spanish, now: now) }

  around { |example| Time.use_zone("America/New_York") { example.run } }

  def term(text, listed_at: nil, language: spanish.language)
    user.captured_terms.create!(language: language, term: text, state: listed_at ? :on_list : :captured, listed_at: listed_at)
  end

  def card(term = nil, at:, language: spanish.language)
    user.flashcards.create!(language: language, captured_term: term, card_type: "definition", front: "f", back: "b", created_at: at)
  end

  describe "#understood" do
    it "cuenta cada palabra nueva de hoy una vez, en la lista o en el mazo" do
      term("hoy en la lista", listed_at: now - 1.hour)
      both = term("hoy y con carta", listed_at: now - 2.hours)
      card(both, at: now - 1.hour)
      card(both, at: now - 50.minutes) # su segunda carta
      older = term("de ayer, al mazo hoy", listed_at: now - 1.day)
      card(older, at: now - 30.minutes)
      card(at: now - 10.minutes) # una carta propia, sin palabra
      term("solo buscada") # se buscó, no se guardó
      term("de ayer", listed_at: now - 1.day)
      old_card = term("con carta vieja", listed_at: now - 3.days)
      card(old_card, at: now - 3.days)
      card(old_card, at: now - 5.minutes) # otra carta de una palabra que ya estaba en tu mazo
      term("otro idioma", listed_at: now - 1.hour, language: create(:language, :italiano))

      expect(activity.new_words_count).to eq(4)
    end

    it "empieza a contar a las 4 am, como el día de estudio" do
      term("a las 3 am", listed_at: Time.zone.local(2026, 12, 17, 3, 0))
      term("a las 5 am", listed_at: Time.zone.local(2026, 12, 17, 5, 0))
      expect(activity.new_words_count).to eq(1)
    end
  end

  it "la meta es la del usuario, o 7" do
    expect(activity.new_words_goal).to eq(7)
    user.update!(daily_new_words_goal: 12)
    expect(described_class.new(user, spanish, now: now).new_words_goal).to eq(12)
  end

  describe "#streak" do
    it "cuenta los días seguidos con algo de aprendizaje, en cualquier idioma" do
      term("hoy", listed_at: now - 1.hour)
      card(at: now - 1.day) # ayer, una carta
      card(at: now - 2.days, language: create(:language, :italiano)).repetitions.create!(quality: 3, created_at: now - 2.days)
      term("hace 4 días", listed_at: now - 4.days) # el hueco de hace 3 días corta la racha

      expect(activity.streak).to eq(3)
      expect(activity).to be_active_today
    end

    it "si hoy aún no hay nada, la racha de ayer sigue viva" do
      card(at: now - 1.day).repetitions.create!(quality: 2, created_at: now - 1.day)
      expect(activity.streak).to eq(1)
      expect(activity).not_to be_active_today
    end

    it "un repaso a las 2 am cuenta para el día anterior; buscar sin guardar no cuenta" do
      card(at: now - 10.days).repetitions.create!(quality: 3, created_at: Time.zone.local(2026, 12, 17, 2, 0))
      term("solo buscada").update!(created_at: now - 1.hour)
      expect(activity.streak).to eq(1)
      expect(activity).not_to be_active_today
    end

    it "sin nada, cero" do
      expect(activity.streak).to eq(0)
    end
  end

  it "la semana va de lunes a domingo, con los días cumplidos y hoy" do
    term("lunes", listed_at: Time.zone.local(2026, 12, 14, 12, 0))
    term("hoy", listed_at: now - 1.hour)
    week = activity.week
    expect(week.map { |d| d[:date].strftime("%a") }).to eq(%w[Mon Tue Wed Thu Fri Sat Sun])
    expect(week.map { |d| d[:done] }).to eq([true, false, false, true, false, false, false])
    expect(week.map { |d| d[:today] }).to eq([false, false, false, true, false, false, false])
  end
end
