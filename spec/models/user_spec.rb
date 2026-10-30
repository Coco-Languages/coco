require "rails_helper"

RSpec.describe User do
  describe "#retention" do
    let(:user) { create(:user) }
    let(:es) { create(:language, :español) }
    let(:card) { user.flashcards.create!(language: es, card_type: "definition", front: "a", back: "b") }

    def log(state, quality, retrievability, at: 1.day.ago)
      card.repetitions.create!(state: state, quality: quality, retrievability: retrievability, created_at: at)
    end

    it "cuenta solo los repasos de cartas ya graduadas" do
      log(:learning, 3, 0.0) # aprendiendo: no cuenta para la retención
      log(:review, 3, 0.9)
      log(:review, 3, 0.9)
      log(:review, 1, 0.8)
      log(:relearning, 3, 0.95)

      r = user.retention
      expect(r).to include(graduated_reviews: 3, passed: 2, retention: 0.667, predicted: 0.867, target: 0.9, reviews: 5)
    end

    it "filtra por idioma y por fecha" do
      log(:review, 1, 0.9, at: 60.days.ago)
      log(:review, 3, 0.9)

      expect(user.retention(since: 30.days.ago)).to include(graduated_reviews: 1, retention: 1.0)
      expect(user.retention(language: "es")[:graduated_reviews]).to eq(2)
    end

    it "sin repasos no inventa números" do
      expect(user.retention).to include(graduated_reviews: 0, retention: nil, predicted: nil, reviews_per_day: nil)
    end
  end
end
