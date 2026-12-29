# La bienvenida v4 de Paco (coco-hq/design/exports/2026-12-20/bienvenida-v4.zip, 20/12/2026), con las
# decisiones de Michael del 21/12 (coco-hq decisions.md): la historia completa de Paco con su texto,
# sin la promesa del 95 % (solo los minutos al día), y la palabra de muestra se vuelve tu primera
# carta solo si tú la añades.
#
# Una palabra recorre la historia según el idioma que aprendes ("figure out" / "me cayó el veinte").
# Lo que está en ese idioma (la canción, el chat, el subtítulo) es contenido y vive aquí; lo que está en
# tu idioma (traducciones, el frente de la carta) va por idioma nativo. La interfaz va en
# config/locales (onboarding.*).
module Onboarding
  NATIVES = %w[es en fr].freeze # los idiomas de la interfaz; "Otro" de Paco espera (sin idioma para él)
  LEARNS = %w[en es].freeze     # "Por ahora, inglés y español" (Paco)
  DEFAULT_LEVEL = 4             # el "Me defiendo" que Paco deja marcado
  GOAL_RANGE = 3..20            # el deslizador de Paco; 7 por defecto (DailyActivity::DEFAULT_NEW_WORDS_GOAL)

  # Minutos al día (Paco, cálculo de ejemplo; Michael, 21/12: quedan los minutos, sin el 95 %)
  MINUTES_UNDERSTAND = 5
  MINUTES_COMMUNICATE = 5
  REVIEW_MINUTES_PER_NEW_WORD = 1.2

  WORDS = {
    "en" => {
      tag: "verb", tone: "cobalt", term: "figure out",
      tr: { "es" => "entender, resolver", "fr" => "comprendre, trouver" },
      lyric_a: "…and I finally ", in_lyric: "figured it out", lyric_b: "",
      subtitle: "You’re pulling my leg.", chat: "See you at the game tonight?", headline: "Five things to do this weekend",
      side1: "pulling my leg", side1_tr: { "es" => "tomarte el pelo", "fr" => "me faire marcher" },
      side2: "the check", side2_tr: { "es" => "la cuenta", "fr" => "l’addition" },
      sub_a: "You’re ", sub_b: ".", chat_a: "Can we get ", chat_b: ", please?",
      my_a: "I finally ", my_wrong: "figure", my_fix: "figured", my_b: " it out!",
      card_front: { "es" => "Por fin lo entendí.", "fr" => "J’ai enfin compris." },
      card_back: "I finally figured it out."
    },
    "es" => {
      tag: "expression", tone: "butter", term: "me cayó el veinte",
      tr: { "en" => "I finally got it", "fr" => "j’ai enfin compris" },
      lyric_a: "…y por fin ", in_lyric: "me cayó el veinte", lyric_b: "",
      subtitle: "¡No manches, güey!", chat: "¿Nos vemos en el partido?", headline: "Cinco planes para este finde",
      side1: "no manches", side1_tr: { "en" => "no way", "fr" => "pas possible" },
      side2: "la neta", side2_tr: { "en" => "the truth", "fr" => "la vérité" },
      sub_a: "¡", sub_b: ", güey!", chat_a: "Te digo ", chat_b: ": me encantó.",
      my_a: "¡Por fin me ", my_wrong: "cae", my_fix: "cayó", my_b: " el veinte!",
      card_front: { "en" => "I finally got it.", "fr" => "J’ai enfin compris." },
      card_back: "Por fin me cayó el veinte."
    }
  }.freeze

  # Paco: una oración por nivel, en el idioma que aprendes (nivel 1..10 = fluency_level)
  LEVEL_PHRASES = {
    "en" => [ "“Hello, my name is Ana.”", "“Coffee, please. Thank you!”", "“I live in Mexico City and I work in design.”",
              "“I’m going to the market later, do you need anything?”", "“I’ve been there twice, but I don’t remember the name.”",
              "“I didn’t get the joke, but I laughed anyway.”", "“If I’d known it was that long, I’d have watched it at home.”",
              "“It’s not my cup of tea, but I see why people love it.”", "“I’d rather not get into it, but let’s just say it backfired.”",
              "“He’s all bark and no bite, so don’t sweat it.”" ],
    "es" => [ "“Hola, me llamo Ana.”", "“Un café, por favor. ¡Gracias!”", "“Vivo en Chicago y trabajo en diseño.”",
              "“Voy al mercado más tarde, ¿necesitas algo?”", "“Ya fui dos veces, pero no me acuerdo del nombre.”",
              "“No entendí el chiste, pero me reí de todos modos.”", "“Si hubiera sabido que era tan larga, la habría visto en casa.”",
              "“No es lo mío, pero entiendo por qué a la gente le encanta.”", "“Prefiero no entrar en detalles, pero digamos que me salió mal.”",
              "“Mucho ruido y pocas nueces, así que ni te preocupes.”" ]
  }.freeze
  LEVEL_CEFR = %w[A1 A1 A2 A2 B1 B1 B2 B2 C1 C2].freeze
  ADVANCED_FROM = 8 # desde aquí, "Coco en tu idioma meta" llega marcado (Paco: índice 7)

  # Lo que aprendes por defecto según tu idioma (Paco): español → inglés, inglés → español
  def self.default_learn(native)
    { "es" => "en", "en" => "es" }[native]
  end

  def self.review_minutes(per_day)
    [ (per_day * REVIEW_MINUTES_PER_NEW_WORD).round, 2 ].max
  end

  # "Añadir mi primera carta": la palabra de la historia, en tu lista y en tu mazo, para repasar ya
  # (cuenta para Entender y para la racha, DailyActivity).
  def self.create_first_card!(user_language, native_code)
    word = WORDS.fetch(user_language.language.code)
    translation = word[:tr][native_code] || word[:tr].values.first
    front = word[:card_front][native_code] || word[:card_front].values.first
    CapturedTerm.transaction do
      term = user_language.captured_terms.find_or_create_by!(term: word[:term]) do |t|
        t.translation = translation
        t.state = :learned
      end
      term.flashcards.first || user_language.flashcards.create!(
        captured_term: term, card_type: :phrase_translation, front: front, back: word[:card_back]
      )
    end
  end
end
