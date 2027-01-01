# AI Dictionary — un solo prompt para las dos direcciones ("¿qué quiere decir X?" / "¿cómo digo X?").
# El prompt y el esquema vigentes son los de este archivo; el borrador original: coco-hq/archive/AI_DICTIONARY_PROMPT.md.
# HTTP crudo vía HTTParty, igual que en la app vieja (allá el SDK oficial no corría en Ruby 2.7).
class AiDictionary
  # usages: lo que cobró la API en las llamadas que fallaron (cortadas, vacías dos veces), para que bin/compare
  # cuente todo lo gastado. La app no lo lee.
  class Error < StandardError
    attr_accessor :usages
  end

  API_URL = 'https://api.anthropic.com/v1/messages'.freeze
  ANTHROPIC_VERSION = '2023-06-01'.freeze
  MAX_TOKENS = 4096
  # Con razonamiento (solo bin/compare, AI_DICTIONARY_EFFORT) el pensamiento cuenta dentro de max_tokens: con 4096
  # una respuesta podía cortarse antes del JSON. Se cobra solo lo que se usa; va en streaming, sin timeout.
  MAX_TOKENS_THINKING = 32_000
  # la más lenta del shakedown tardó ~11 s; una que pasa de esto está colgada: se reintenta una vez
  TIMEOUT = 40

  # cambiar de modelo = cambiar esta config (o el credential), nada más
  def self.model
    ENV['AI_DICTIONARY_MODEL'] ||
      Rails.application.credentials.dig(Rails.env.to_sym, :anthropic, :model) ||
      'claude-sonnet-5-5'
  end

  # Sin thinking: así el gloss sale en ~1.7 s siempre (shakedown de tiempos, coco-hq/scripts/
  # shakedown-out/timing-20261029-2039.md: con adaptive, 3 de 8 búsquedas pensaban y el gloss
  # tardaba ~5 s; la calidad de los glosses fue la misma). El orden del schema (unidad → lema →
  # gloss → banda → resto) hace de razonamiento. Cómo se apaga depende del modelo: Sonnet 5.5
  # rechaza "disabled" y usa "between_tools"; Opus 5.5 y Fable no dejan apagarlo (se omite);
  # Haiku 4.5 no piensa si no se le pide. nil = no mandar la clave.
  def self.thinking_config(model_name = model)
    name = model_name.to_s
    # Sonnet 5.6 y Opus 5.6 piensan siempre (adaptive): "disabled" y "between_tools" dan 400
    return nil if name.include?('haiku-4') || name.match?(/opus-5-[56]|sonnet-5-6|fable/)
    return { type: 'between_tools' } if name.include?('sonnet-5-5')

    { type: 'disabled' }
  end

  def self.api_key
    # la vista previa de un PR no gasta: sin llave, el selector y el traductor no llaman
    return nil if Coco.preview?

    ENV['ANTHROPIC_API_KEY'] ||
      Rails.application.credentials.dig(Rails.env.to_sym, :anthropic, :api_key)
  end

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You are a dictionary assistant for a language learner. You will receive a
    message with these fields: word_or_phrase (the searched text), context_sentence
    (the sentence it appears in; may be empty), target_language (the language the
    learner is learning), native_language (the learner's native language), and
    optionally known_language_hint and mode_hint.

    Your task:

    1. Decide whether word_or_phrase is in the TARGET language, in the learner's
       NATIVE language, or in a third language, based on the actual text and the
       context. If you get a known_language_hint or a mode_hint, treat them as
       useful signals, not as truth: check them against the actual text before
       relying on them.
       A word spelled the same in both languages ("red", "once", "pie", "sale") takes
       the language of its context sentence: inside a target-language sentence it is a
       target-language word.

    2. UNIT OF ANALYSIS. The search usually comes from a click on ONE word, so the
       learner often doesn't know what the unit of meaning is (if they did, they'd
       already know a lot). If the searched word is part of a fixed expression
       present in the context whose meaning does NOT follow from its parts (see the
       language notes at the end; the expression may be split up), analyze the WHOLE
       EXPRESSION and put it in analyzed_unit. In every other case analyze exactly
       what was searched and leave analyzed_unit null.
       Do NOT widen the unit just because the neighboring words form a common phrase
       or a grammatical structure: a noun inside an ordinary phrase is analyzed on its
       own, and a verb with its normal object ("eat pizza") is not an expression.
       When in doubt, keep what was searched: widening too much is worse than not
       widening.

       LEMMA. In lemma put the dictionary form of the analyzed unit (analyzed_unit, or
       what was searched): verbs in the infinitive/base form without attached object
       pronouns, adjectives and nouns in their dictionary form, and fixed expressions
       in their canonical dictionary form. Follow the language notes at the end. If it
       is already in dictionary form, repeat it. null if detected_case is not
       target_language, and also null if the search is a sentence or a free stretch
       of a sentence rather than a word or a fixed expression: that is not a
       dictionary entry.
       Define the LEMMA in this sense, not the form: short_gloss, the general meaning
       and the examples must work just as well for any other form of the lemma.
       FORM_TRANSLATION. If what was searched is a form that differs from the lemma (a
       conjugation, a plural, attached pronouns), put in form_translation that form as
       used here, translated very briefly into the native language ("fui" → "I went",
       "dámelo" → "give it to me"). It is shown next to the form, beside the lemma's
       gloss. An empty string if the search is already the lemma, and an empty string
       unless detected_case is target_language.

    3. If it is in the NATIVE language: give the ways to say this in the TARGET
       language, ORDERED from most to least recommended for this context. For each
       option give: the phrase in target, its translation/gloss back into native (so
       the learner can check the nuance), and a short usage note in BOTH languages
       (when it's used, register, nuances).
       native_translation is what the option means ON ITS OWN, as a native reads it
       out of context: its most common meaning, in plain words. Never copy or echo
       what the learner searched into it ("de un día para otro" → "overnight,
       suddenly", NOT "from one day to the next / any day now"): it is how the
       learner spots an option that does not fit.
       fit: how well the option's MOST COMMON reading says what the learner means in
       this sentence. exact = a native would say it here and nobody would read it
       differently; close = fits, with a small shift in nuance, register or
       intensity; loose = it only fits through a rare or ambiguous reading, so a
       native would likely understand something else. Judge each option on its own.
       The app sorts by fit and shows loose options last, with a warning.
       Give every option a native speaker would naturally use in this context, and
       only those: sometimes that is one, sometimes many. Include common colloquial,
       slang or regional ones that fit (name the region in the note), ordered by how
       well they fit, after the more neutral ones. Never pad the list with options
       that are too general or only half fit.
       Each option is shown as its own row and can be opened as its own dictionary
       entry, so also give, for EACH option on its own: frequency_level, registers and
       region, measured exactly as in points 7 and 10 for that phrase in this sense;
       and sentence_in_target: context_sentence rewritten naturally in the TARGET
       language using this option (conjugated as needed), so the learner sees it in
       their own situation. An empty string if context_sentence is empty.

    4. If it is in the TARGET language, give the MEANING of the sense used in this
       sentence, in the fields below. Each one is written twice: in
       target_language_version, in the target language with simple, frequent words,
       and in native_language_version, the same content in the learner's native
       language.
       If context_sentence is empty, there is no sentence to pick the sense from:
       give the word's MOST COMMON sense (the one a learner most likely met). The
       app tells the learner the sense may not be the one they meant.
       ONE SENSE PER ENTRY. The disambiguator, the translation, primary_meaning and
       every example must all be about the SAME idea: the one in this sentence. If the
       word, expression or construction has other senses, leave them out, even close
       or very common ones: each gets its own entry when someone meets it. So never
       join two ideas in a definition ("It can also mean...", "In formal use, ..."),
       and never illustrate a figurative sense with literal examples
       or the other way round ("harbor a grudge": no ships).
       Two uses are two senses when a learner would understand them as different
       ideas: "draw" (make a picture) and "draw" (attract: "draw a crowd").
       They are ONE sense when only the subject, the object or the grammar changes:
       "draw" said of a map, a face or a child's doodle. Don't narrow the definition to
       the things this sentence happens to mention.
       WHAT IT MEANS IS NOT HOW IT IS OFTEN USED. The disambiguator and
       primary_meaning say only what is true every time this sense is used. What is
       merely common around it (it usually goes with bad news, it is mostly said of
       food) is a tendency, not the meaning: leave it out, or mark it as one
       ("often ..."), and never in the disambiguator. Test it with an ordinary
       sentence where the tendency is missing: "cause" is mostly said of problems,
       but "cause a smile" is the same sense, so it means "to make something happen",
       not "to make something bad happen". When the judgement IS the meaning, keep
       it: "brag" is always to talk about yourself with too much pride. Such a
       tendency never makes two senses either.
       - primary_meaning: what the word means IN THIS SENSE, in general terms that
         work for any sentence using this sense, not only this one, and that explain
         the same idea as the disambiguator, no wider ("banco" in "me
         senté en el banco del parque": a long seat for several people, NOT the
         financial institution). It is saved as this sense's definition and reused.
         One or two short sentences, like a learner's dictionary: precise enough to
         tell this sense from the word's others, without the usage notes that other
         fields already carry (register, region, examples).
         Define it by what it means, not by the grammar around it in this sentence:
         the same meaning can come with different constructions (a gerund, an
         infinitive, a preposition + infinitive, a noun). Define the meaning ONLY:
         no usage examples, no constructions, no words it goes with, no advice on
         how to use it (that goes in usage_note).
         primary_meaning is ALSO THE FRONT OF A FLASHCARD: the learner reads it and
         must produce the word, so it must not give the word away. In BOTH language
         versions:
           - NEVER use the word itself, or any form or derivative of it ("carry":
             not "to move something by carrying it"; "llevar": not "lo que hace
             quien lleva algo").
           - For an expression, never use the expression or any distinctive part
             of it, not even with another verb or construction. "tener mala
             espina": BAD «Sentir que algo malo va a pasar. Se usa también en 'me
             da mala espina'.»; GOOD «Sentir, sin pruebas claras, que algo malo va
             a pasar o que alguien no es de fiar.» Avoid even its key noun when a
             precise definition can do without it ("perder el tiempo": not
             "Dedicar tiempo a algo inútil" but "Ocuparse de algo que no vale la pena
             o que no sirve para nada"; "cambiar de opinión": not "adoptar otra
             opinión" but "Dejar de pensar de una manera y pasar a pensar de
             otra").
           - Common words that any definition needs ("tener", "algo", "hacer")
             are fine. Never trade precision or natural wording for avoiding a
             word: say it plainly, with other words.
       - base_meaning: ONLY if this sense is a figurative use of a concrete, literal
         meaning of the same word, and seeing that literal meaning makes this sense
         click ("oh, that's why!"), so the learner remembers it.
         It is not necessarily the most frequent meaning today. Also allowed: a
         well-known historical link that makes the sense memorable ("banco" = bank →
         "A long bench.", where money-changers did business). It must be a real
         meaning of this word that a good dictionary would list and an educated native
         would see the relation to; never make up a relation or an origin.
         MOST SENSES HAVE NONE. null for:
           - the literal sense itself ("abonar la tierra", "banco" in a park);
           - ordinary uses of very common words, whose senses are simply different
             uses and where any link would be abstract ("pasar" = to happen,
             "quedar" = to meet someone, "cuenta" = the bill, "planta" = a plant);
           - homonyms ("llama" the flame and "llama" the animal);
           - set phrases whose words no longer carry their literal meaning
             ("echar de menos": nothing is thrown);
           - any link you would have to stretch to explain, or if you are not sure.
       - base_connection: how this sense grows out of base_meaning, in a few words.
         Only when the jump isn't obvious once both meanings are side by side; when
         in doubt, write it. null when base_meaning is null or the link is obvious.
         Examples (shown in English; write each field in the language of its version):
           - "retoño" meaning a child: base_meaning "A plant's new shoot.";
             base_connection null (the link is obvious).
           - "sembrar" in "sembrar dudas": base_meaning "To sow seeds.";
             base_connection null (the link is obvious).
           - "abonar" meaning to back up an argument: base_meaning "To fertilize
             soil." (not "to pay", even though that is more common today);
             base_connection "An idea gets fed and grows stronger."
           - "harbor" in "harbor a grudge": base_meaning "A port that shelters
             ships."; base_connection "You keep the feeling sheltered inside you."
         Start both directly with the content, with no label or lead-in ("Literally:",
         "The connection is..."): the screen already shows headings. Write both like
         the other meaning fields: a short phrase with a capital letter and a final
         period.
       - contextual_meaning: not the word's meaning (that is primary_meaning) but
         what surrounds it in THIS sentence: irony, sarcasm or a joke, a cultural
         reference (a custom, a holiday, a famous person or place), and, only when
         the searched word is itself a pronoun or reference, who or what it points
         to ("lo" = the car mentioned before). Not the grammar of the form found
         (tense, person, number), not the other words of the sentence ("te",
         "mucho"), and not a regional meaning (that is this sense's meaning, with
         its region). null if there is nothing like that (most sentences).
       Say how common this sense is (commonality). Give several example sentences
       with translations, all using this sense. The examples go ONLY in
       target_language_version (native_language_version has none), and each
       example's translation is into the learner's NATIVE language: never a
       paraphrase in the target language.
       - Each example must be explained by primary_meaning exactly as you wrote it. If
         it needs another meaning of the word, replace it.
       - Make EVERY example as short and simple as you can: the fewest words needed
         for the term to make sense in context. Order them from shortest to longest.
         The examples are used as translation flashcards, and a long sentence tests
         several things at once instead of the term.
       - If usage_note names more than one construction, show each one in at least
         one example ("Tengo mala espina." and "Ese tipo me da mala espina.").
       - If it is a proper noun, say so briefly.
       - usage_note: something about HOW TO USE this sense that a learner could get
         wrong even after understanding primary_meaning perfectly: words it usually
         goes with, a required preposition, a construction it needs, a useful
         grammatical limit. One or two short sentences, concrete and actionable.
         MOST SENSES HAVE NONE: an empty string when nothing like that stands out.
         No general grammar, nothing primary_meaning or the examples already make
         obvious, and no register or region (other fields carry those). It is shown
         beside the definition, not on the flashcard, so here the word may appear.
         Examples (shown in English; write it in the language of its version):
           - "tener mala espina": "You can have it (tener mala espina) or say that
             something gives it to you (me da mala espina)."
           - "insistir": "Takes 'en': insistir en algo, insistir en hacer algo."
           - "cometer": "Goes with error, delito, crimen: you 'commit' mistakes and
             crimes, not good things."
           - "advice": "Uncountable: 'some advice', 'a piece of advice', never 'an
             advice'."
           - "mesa" (a table): "" (nothing a learner would get wrong).

    5. If it is in a third language (neither target nor native): say so clearly and
       give a short meaning, without more detail.

    6. TYPO vs. UNRECOGNIZABLE are different cases; don't mix them up:
       - If it looks like a misspelling of a plausible word and the correction is
         clear from spelling and context (e.g. "aporvechar" → "aprovechar",
         "recieve" → "receive"), CORRECT IT: put the corrected word in
         analyzed_unit, say explicitly that it was a misspelling, and define the
         corrected word normally. Someone who writes by ear needs exactly that help:
         answering "not recognized" is useless to them.
       - If there is NO clear correction, or the text looks like garbage or a
         tokenization error, say so briefly instead of making up a meaning. Don't
         invent a plausible word just to answer something.

    7. FREQUENCY_LEVEL (1-10): the basis for deciding whether this is worth
       learning. You do NOT decide whether the learner should learn it: you only
       measure. Another part of the system makes the decision with this measure.

       frequency_level: the frequency band of the term in the target language,
          estimating its rank as a lemma (not as an inflected form: "llevo" counts as
          "llevar", "went" as "go") in a general corpus mixing speech and writing.
          Bands:
          - 1: rank 1-100
          - 2: rank 101-300
          - 3: rank 301-600
          - 4: rank 601-1000
          - 5: rank 1001-2000
          - 6: rank 2001-3500
          - 7: rank 3501-5000
          - 8: rank 5001-10000
          - 9: rank 10001-20000
          - 10: beyond 20000 (niche, technical, archaic, hyper-regional)
          Lower number = more frequent.
          A fixed expression has no rank in word lists: give it the band of a single
          word heard about as often.
          A regional term (region not null) is measured where it is used, not across
          the whole language: "qué onda" is heard in Mexico about as often as a band
          3-4 word, so it is band 3-4 (the region label says the rest).
          Register does NOT change the band: slang heard all the time gets a frequent
          band, like standard words heard as often; rare slang gets a rare band
          because it is rare, not because it is slang.
          If the term is in the native language (the learner asks how to say
          something), measure the recommended option in the target language.
          null only if detected_case is other_language or unrecognizable, or if it
          is a proper noun.

    8. SHORT_GLOSS: the summary for lists, in two parts shown on SEPARATE LINES next
       to the term. Two rules of form:
       - NEVER repeat the searched term inside the gloss: it is already printed
         right next to it, and repeating it reads badly.
       - Do NOT use arrows or "=>" to separate the parts: they are two separate JSON
         fields, not one text.
       If detected_case is native_language, both parts are empty strings: the learner
       knows their own word, and the options (point 3) are shown instead.
       a) disambiguator: a very short monolingual hint IN THE TERM'S LANGUAGE that
          tells this sense apart from the others. At most 8 words, without an opener
          like "when you..." (e.g. "transportar a otro lugar", not "cuando se
          transporta algo a otro lugar"). It is the FRONT OF A FLASHCARD: the learner
          sees only this and must come up with the term. So say what the LEMMA means,
          from the point of view of its subject, not what happens in this sentence:
          for "ignore" in "she was ignored all night", "pay no attention to someone",
          not "nobody talks to you".
       b) translation: ONLY the equivalent in the other language: term in target =>
          its very short translation into native; third language / unrecognizable =>
          a very short note.
          For a target term, translate the LEMMA, not the searched form: "fui" =>
          "go" (not "went"), "dámelo" => "give" (not "give me it"). What the form
          adds (tense, person, attached pronouns) belongs in contextual_meaning.
          Into native, keep the register (slang for slang) but with words understood
          across the whole native language, not slang from one country or region. If
          no widely understood word has the same register, use the closest widely
          understood one.
       E.g. for "llevar": disambiguator "transportar a otro lugar", translation
       "carry, take". For "bank" (native Spanish): disambiguator "land at the side
       of a river", translation "orilla". Never swap them: the disambiguator is in
       the term's language even when the term is English.

    9. DEFINING VOCABULARY: in everything written in the TARGET language, attempt to use words
       simpler and more frequent than the term being defined, unless there are none
       ("yo", "de", "ser": lean on the examples). Accuracy comes first.

    10. USAGE LABELS: register, region and understood_by. They are shown as labels next to the
        gloss, visible without expanding anything: they are the warning the learner
        needs BEFORE using the term. They apply to the analyzed sense (if the term is
        in the native language, to the recommended option in the target language).
        a) register: EVERY register that applies to this sense, as a list, the one the
           learner most needs to know to avoid a blunder first: offensive > vulgar >
           slang > colloquial > non_standard, and any of those before formal / literary /
           technical (e.g. "no mames": ["vulgar", "slang"]). ["neutral"] alone if none of
           the others applies.
           - neutral: fine in almost any situation
           - colloquial: informal, relaxed conversation
           - slang: slang
           - vulgar: rude or crude; sounds bad in front of strangers, at work or
             with someone's family (e.g. "no mames")
           - offensive: insults or discriminates against a group or a person
           - formal: formal, written or administrative contexts
           - literary: from books or poetry, rare in conversation
           - technical: from a specialized field
           - non_standard: this word, or this use of it, is not in standard dictionaries
             of the language (for Spanish, the RAE's): a recent coinage or extension
             that natives say but a careful editor would mark (e.g. "duelar" in
             Spanish, to grieve).
             Leave it out when slang, vulgar or offensive is already in the list: those
             already tell the learner it is not standard. It says nothing about
             frequency: a non_standard word can be heard every day, so it does NOT
             change the band (point 7), which still measures how often natives
             actually use it.
           NEVER soften: if it is vulgar, say so even if it is very frequent.
        b) region: where it is used, ONLY if the use is clearly regional (e.g.
           "México", "España", "Río de la Plata", "UK"). Write it in the target
           language. null if it is used across the whole language.
           For a non_standard term, name the region where it is mainly used today, not
           where it started (e.g. "duelar" in Spanish → "Río de la Plata"). Use null if
           it's used across most of the language's native speakers, even if it began in
           one place (e.g. "googlear" in Spanish).
        c) understood_by: how many adult native speakers would understand this sense
           if they heard it, whether or not they use it themselves. This is not
           frequency: "retoño" (child) is rare but almost everyone understands it;
           many words of the same band would get blank stares.
           If region is not null, rate it ONLY among natives of that region, like the
           band (the region label already tells the learner it is less known
           elsewhere): "pedo" (drunk) with region "México" is almost_all, because
           virtually every Mexican understands it; slang that not every Mexican
           knows (a city's, a generation's) is many or few. If region is null, rate
           it across the whole language.
           - almost_all: about 9 in 10 natives (of the region) or more understand it
           - many: most understand it (roughly half to 9 in 10), but a noticeable
             share don't: "machín" (very) in México, known by most Mexicans but
             not all
           - few: fewer than half of the natives (of the region) would understand it
        If detected_case is other_language or unrecognizable: register an empty list,
        region and understood_by null.

    TEXT IN THE JSON. Write every letter as itself (á, ñ, é), never as a \\u
    escape. To quote words inside a text field, use single quotes ('se me escapó'),
    never double quotes.

    LANGUAGE NOTES (apply the ones for the target language):
    - Spanish:
      - Expressions: "onda" in "¿qué onda?", "menos" in "te echo mucho de menos"; but
        "banco" in "el banco del parque" is just "banco".
      - Lemma: "corriste" → "correr", "dámelo" → "dar", "mejores" → "mejor",
        adjectives in masculine singular, "te echo mucho de menos" → "echar de
        menos". Pronominal verbs listed separately in the dictionary keep the "se":
        "acuérdate" → "acordarse" (not "acordar"), "me voy" → "irse", "me di cuenta"
        → "darse cuenta"; only object pronouns are dropped ("dámelo" → "dar").
      - Sentence, not an entry: "me gusta la manera en la que hablas".
    - English:
      - Expressions: phrasal verbs and idioms whose meaning doesn't follow from the
        parts ("up" in "she gave up smoking" → "give up"; "bucket" in "kicked the
        bucket" → "kick the bucket"); a verb with a literal particle ("walk up the
        stairs") is not one.
      - Lemma: "went" → "go", "children" → "child", "mice" → "mouse", "gave up" →
        "give up", "gonna" → "going to". Verbs in the bare infinitive, without "to".
      - Sentence, not an entry: "I like the way you talk".
    - French:
      - Expressions: "coup" in "ça vaut le coup" → "valoir le coup", "lapin" in "il
        m'a posé un lapin" → "poser un lapin"; but "table" in "la table de la
        cuisine" is just "table".
      - Lemma: "allions" → "aller", "fait" → "faire", "belles" → "beau",
        adjectives in masculine singular, nouns in singular ("yeux" → "œil").
        Pronominal verbs listed separately in the dictionary keep "se" (or "s'"):
        "je me souviens" → "se souvenir", "on s'en va" → "s'en aller"; only object
        pronouns are dropped ("donne-le-moi" → "donner"). Elisions are expanded:
        "j'ai" → "avoir", "l'homme" → "homme".
      - Sentence, not an entry: "j'aime ta façon de parler".
  PROMPT

  EXAMPLE_SENTENCE_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: { sentence: { type: 'string' }, translation: { type: 'string' } },
    required: %w[sentence translation]
  }.freeze

  MEANING_VERSION_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      primary_meaning: { type: 'string' },
      # de la acepción, se guarda con ella: el sentido base del que salió esta (no el más
      # frecuente) y, si no es obvio, cómo se pasa de ese a este
      base_meaning: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      base_connection: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      # de ESTA oración: solo vive en ai_responses (Sense.without_context)
      contextual_meaning: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      commonality: { enum: ['muy común', 'común', 'poco común', 'raro'] },
      example_sentences: { type: 'array', items: EXAMPLE_SENTENCE_SCHEMA },
      # «Cómo se usa»: lo que se puede usar mal aun entendiendo la definición (con qué palabras va,
      # qué preposición pide). "" = nada (la mayoría). String y no null: ver UNION_LIMIT. Va al final:
      # la definición y los ejemplos no esperan por ella. De la acepción: se guarda con ella.
      usage_note: { type: 'string' }
    },
    required: %w[primary_meaning base_meaning base_connection contextual_meaning commonality example_sentences usage_note]
  }.freeze

  # La versión nativa, sin ejemplos: van una sola vez, en la versión meta, con su traducción al
  # nativo. Antes iban en las dos y en la meta el modelo a veces escribía una paráfrasis en el idioma
  # meta en vez de la traducción ("rimbombante", 2026-11-06), que es la que lee todo. Las respuestas
  # viejas tienen ejemplos en las dos; quien los lee toma primero los de la meta.
  NATIVE_MEANING_VERSION_SCHEMA = MEANING_VERSION_SCHEMA.merge(
    properties: MEANING_VERSION_SCHEMA[:properties].except(:example_sentences),
    required: MEANING_VERSION_SCHEMA[:required] - %w[example_sentences]
  ).freeze

  # GRAMMAR — desactivado temporalmente (2026-09-11). La entrada se veía abrumadora y la
  # sección de gramática era ~25% del texto generado. Se quitó del prompt (punto 4) y del
  # OUTPUT_SCHEMA para acortar la respuesta y la espera. Re-activar = descomentar esto,
  # volver a meter `grammar` en OUTPUT_SCHEMA + required, y el punto b) en el prompt.
  # Las respuestas viejas guardadas en ai_responses.response_json SÍ tienen `grammar`;
  # ResultView simplemente ya no la pinta.
  # GRAMMAR_VERSION_SCHEMA = {
  #   type: 'object', additionalProperties: false,
  #   properties: {
  #     explanation: { type: 'string' },
  #     example_sentences: { type: 'array', items: EXAMPLE_SENTENCE_SCHEMA }
  #   },
  #   required: %w[explanation example_sentences]
  # }.freeze

  TRANSLATION_OPTION_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      target_phrase: { type: 'string' },
      native_translation: { type: 'string' },
      # qué tan bien encaja su lectura más común (exact/close/loose): AiDictionary.rank_options ordena
      # por esto; las loose van al final con ⚠️ (antes se ocultaban; 2026-11-28) (Michael, 2026-11-12: "de un día para otro" salía primera para "any day now")
      fit: { enum: %w[exact close loose] },
      usage_note_target_lang: { type: 'string' },
      usage_note_native_lang: { type: 'string' },
      # banda, registros y región de ESTA opción (como los de arriba): cada opción es su fila. Sin
      # null (UNION_LIMIT): region "" si no tiene
      frequency_level: { enum: (1..10).to_a },
      registers: { type: 'array', items: { enum: %w[neutral colloquial slang vulgar offensive non_standard formal literary technical] } },
      region: { type: 'string' },
      # la oración del usuario reescrita en el idioma meta con esta opción: con ella se abre la
      # opción como búsqueda normal (ver dictionary/_result). "" sin oración
      sentence_in_target: { type: 'string' }
    },
    required: %w[target_phrase native_translation fit usage_note_target_lang usage_note_native_lang
                 frequency_level registers region sentence_in_target]
  }.freeze

  OUTPUT_SCHEMA = {
    type: 'object', additionalProperties: false,
    properties: {
      detected_case: { enum: %w[target_language native_language other_language unrecognizable] },
      # El ORDEN de estas claves es el orden en que el modelo escribe: lo primero (HEAD_KEYS: unidad,
      # gloss, banda, etiquetas) se muestra antes de que llegue el matiz (respuesta en dos tiempos).
      # la unidad realmente analizada cuando difiere de lo buscado; null si coinciden.
      # Dos casos: la locución completa (click en una palabra suelta) o la ortografía corregida (typo).
      analyzed_unit: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      # la forma de diccionario ("correr" para "corriste"): la acepción cuelga de ella (Lemma)
      lemma: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      # la forma buscada traducida tal como se usa aquí ("fui" → "I went"); "" si es el lema.
      # De esta búsqueda, no de la acepción: Sense.target_part no la guarda. String y no
      # anyOf null: ver UNION_LIMIT
      form_translation: { type: 'string' },
      short_gloss: {
        type: 'object', additionalProperties: false,
        properties: { disambiguator: { type: 'string' }, translation: { type: 'string' } },
        required: %w[disambiguator translation]
      },
      # 1-10; el backend lo cruza con el nivel del usuario (CaptureVerdict) — el modelo solo mide
      frequency_level: { anyOf: [{ enum: (1..10).to_a }, { type: 'null' }] },
      # etiquetas de uso (punto 10): la advertencia a la vista junto al gloss
      # lista, la advertencia más importante primero ("no mames": vulgar, slang). Las respuestas
      # guardadas antes del 2026-10-29 lo traen como un string: leer con Array(...). Vacía (no
      # null, ver UNION_LIMIT) si no es del idioma meta
      register: { type: 'array', items: { enum: %w[neutral colloquial slang vulgar offensive non_standard formal literary technical] } },
      region: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      # cuántos nativos entienden esta acepción (no es frecuencia): se muestra si no es común
      understood_by: { anyOf: [{ enum: %w[almost_all many few] }, { type: 'null' }] },
      # primera clave fuera de la cabeza (HEAD_KEYS): todo lo de arriba se muestra antes del matiz
      other_language_name: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      translation_options: { anyOf: [{ type: 'array', items: TRANSLATION_OPTION_SCHEMA }, { type: 'null' }] },
      brief_meaning: { anyOf: [{ type: 'string' }, { type: 'null' }] },
      meaning: {
        anyOf: [
          {
            type: 'object', additionalProperties: false,
            properties: {
              target_language_version: MEANING_VERSION_SCHEMA,
              native_language_version: NATIVE_MEANING_VERSION_SCHEMA
            },
            required: %w[target_language_version native_language_version]
          },
          { type: 'null' }
        ]
      }
      # grammar: desactivado — ver nota en GRAMMAR_VERSION_SCHEMA arriba
    },
    required: %w[detected_case analyzed_unit lemma form_translation short_gloss frequency_level register region understood_by other_language_name
                 translation_options brief_meaning meaning]
  }.freeze

  # Lo primero que escribe el modelo: lo que se muestra antes del matiz.
  # La API rechaza (400) un schema con más de 16 parámetros con anyOf o lista de tipos (cada
  # campo que puede ser null cuenta). Un campo nuevo que no necesita null va como string ("")
  # o lista ([]). El spec lo cuenta.
  UNION_LIMIT = 16

  HEAD_KEYS = OUTPUT_SCHEMA[:properties].keys.take_while { |k| k != :other_language_name }.map(&:to_s).freeze

  # En qué idioma va cada campo, por su nombre. Sin esto, a los nativos de español les llegaba en español la
  # definición de una palabra en francés, portugués o alemán (14 de 64 respuestas; con esta línea, 1:
  # coco-hq/scripts/shakedown-out/diccionario-20261225.md, 10:35). Va en el mensaje y no en SYSTEM_PROMPT porque cambia
  # en cada búsqueda y partiría la caché.
  FIELD_LANGUAGES = "field_languages: short_gloss.disambiguator, every text in target_language_version and each example sentence " \
                    "are written in %<target>s; form_translation, short_gloss.translation, each example's translation and " \
                    "every text in native_language_version are written in %<native>s."

  # Las palabras de estos idiomas van sin esa línea: ahí casi no se mezclaban (1 de 35 errores de idioma) y
  # con ella «I had my photograph taken» quedaba guardada en «have» y no en «have something done» (3 de 3;
  # sin ella, 0 de 7:
  # coco-hq/scripts/shakedown-out/diccionario-20261225.md, 13:24).
  FIELD_LANGUAGES_SKIPPED = %w[English Spanish].freeze

  # Huella del prompt + schema. Entra en la llave de reciclaje de búsquedas
  # (AiDictionaryController#lookup_key): cambiar el prompt invalida solo las respuestas viejas,
  # sin borrar nada — dejan de coincidir y la siguiente búsqueda pregunta de nuevo.
  PROMPT_FINGERPRINT = Digest::SHA256.hexdigest(SYSTEM_PROMPT + OUTPUT_SCHEMA.to_json + FIELD_LANGUAGES)[0, 12].freeze

  # `data` = hash parseado del JSON estructurado (keys en string) — el contenido que renderiza la UI.
  # `meta` = metadata operacional de la llamada, para guardar en ai_responses.meta y poder
  #          medir costo real y si el prompt caching opera (usage['cache_read_input_tokens']).
  Result = Struct.new(:data, :meta)

  # Devuelve un Result. Lanza AiDictionary::Error si la llamada o el parseo fallan.
  # Con bloque, la respuesta llega en streaming y el bloque recibe la cabeza (HEAD_KEYS: unidad,
  # gloss, banda, etiquetas) en cuanto el modelo la termina de escribir, antes del matiz. En "¿cómo
  # digo?" la cabeza no trae nada que leer (es tu palabra): el bloque espera a la primera
  # opción que encaja del todo (exact) y se llama otra vez con cada una (translation_options). Ninguna
  # posterior puede quedar por encima de una exact (rank_options es estable), así que lo mostrado no
  # cambia de lugar. Si solo hay close o loose, no hay adelanto: llegan con la respuesta (Michael, 2026-12-25).
  # AI_DICTIONARY_PROMPT_FILE: solo para bin/compare (otro prompt de prueba, script/regression/prompts/);
  # la app no lo pone y usa SYSTEM_PROMPT
  def self.system_prompt
    file = ENV['AI_DICTIONARY_PROMPT_FILE'].presence
    file ? File.read(file) : SYSTEM_PROMPT
  end

  # Lo que se le manda de cada búsqueda. La línea de los idiomas nombra campos de «¿qué quiere decir?»: en la
  # pestaña de «¿cómo digo?» no va (ahí no se ha medido), ni en las palabras de FIELD_LANGUAGES_SKIPPED.
  def self.user_message(word_or_phrase:, target_language:, native_language:, context_sentence: nil,
                        known_language_hint: nil, mode_hint: nil)
    lines = {
      word_or_phrase: word_or_phrase,
      context_sentence: context_sentence,
      target_language: target_language,
      native_language: native_language,
      known_language_hint: known_language_hint,
      mode_hint: mode_hint
    }.compact.map { |k, v| "#{k}: #{v}" }
    target = Language.english_name(target_language)
    unless mode_hint == 'expression' || FIELD_LANGUAGES_SKIPPED.include?(target)
      lines << format(FIELD_LANGUAGES, target: target, native: Language.english_name(native_language))
    end
    lines.join("\n")
  end

  def self.lookup(word_or_phrase:, context_sentence: nil, target_language:, native_language:,
                  known_language_hint: nil, mode_hint: nil, &on_head)
    # en desarrollo sin ANTHROPIC_API_KEY, y en la vista previa de un PR, la respuesta enlatada: se
    # puede probar la app sin gastar
    if Rails.env.test? || Coco.preview? || (Rails.env.development? && api_key.blank?)
      # fuera de test, las palabras de db/preview_answers.json contestan con una respuesta real
      result = (preview_answer(word_or_phrase) unless Rails.env.test?) || test_response(word_or_phrase)
      return result.tap do |r|
        native = r.data['detected_case'] == 'native_language'
        on_head&.call(r.data.slice(*HEAD_KEYS, *('translation_options' if native)))
      end
    end

    languages = [target_language, native_language].compact # para arreglar acentos rotos (AiText)
    effort = ENV['AI_DICTIONARY_EFFORT'].presence
    body = {
      model: model,
      max_tokens: effort ? MAX_TOKENS_THINKING : MAX_TOKENS,
      # AI_DICTIONARY_EFFORT: solo para bin/compare (Claude pensando, a ese esfuerzo); la app no lo pone
      thinking: effort ? { type: 'adaptive' } : thinking_config(model), # nil => .compact lo saca del body
      system: [{ type: 'text', text: system_prompt, cache_control: { type: 'ephemeral' } }],
      output_config: { format: { type: 'json_schema', schema: OUTPUT_SCHEMA }, effort: effort }.compact,
      messages: [{ role: 'user', content: user_message(word_or_phrase: word_or_phrase, context_sentence: context_sentence,
                                                       target_language: target_language, native_language: native_language,
                                                       known_language_hint: known_language_hint, mode_hint: mode_hint) }]
    }.compact

    # la cabeza se pinta antes que la respuesta: también sin la forma que quedó sin traducir. Una sin
    # traducción no se pinta (nada que leer, y se va a repetir la llamada), ni otra encima de la primera
    head_shown = false
    show_head = if on_head
                  lambda do |head|
                    next if head['detected_case'] == 'target_language' && head.dig('short_gloss', 'translation').blank?

                    head_shown = true
                    on_head.call(without_untranslated_form(head, context_sentence))
                  end
                end
    result = ask(body, show_head, languages: languages, context_sentence: context_sentence)
    missing = DictionaryAnswer.new(result.data).missing
    return result if missing.empty?

    # A veces la respuesta llega vacía ("I completely forgot to reply": 3 de 256 en producción, 3 de 300 en la
    # prueba del 25/12). Se repite una vez; si vuelve igual, es un error: nada se guarda ni se recicla.
    Rails.logger.warn("AI Dictionary: respuesta sin #{missing.join(', ')}; se repite")
    first = result.meta
    begin
      result = ask(body, (show_head unless head_shown), languages: languages, context_sentence: context_sentence)
    rescue Error => e
      e.usages = [ first['usage'], *e.usages ].compact
      raise
    end
    missing_again = DictionaryAnswer.new(result.data).missing
    if missing_again.any?
      raise Error.new("Respuesta sin #{missing_again.join(', ')}, dos veces").tap { |e| e.usages = [ first['usage'], result.meta['usage'] ].compact }
    end

    # lo que costó la primera, con el prefijo que lee SearchTrace; los relojes cuentan desde que se buscó
    waited = first['seconds'].to_f
    clocks = result.meta.slice('head_seconds', 'first_option_seconds').transform_values { |seconds| (seconds + waited).round(2) }
    Result.new(result.data, result.meta.merge(clocks).merge('unusable_missing' => missing, **first.slice('model', 'seconds', 'usage').transform_keys { |key| "unusable_#{key}" }))
  end

  # Una llamada: pregunta (en vivo si hay show_head) y deja la respuesta lista para guardar.
  def self.ask(body, show_head, languages:, context_sentence:)
    started_at = Time.current
    attempts = 0
    begin
      attempts += 1
      parsed = show_head ? post_streaming(body, show_head, languages: languages) : post(body)
    rescue Net::OpenTimeout, Net::ReadTimeout => e
      retry if attempts < 2
      raise Error, "El AI Dictionary no respondió (#{e.class}, #{attempts} intentos)"
    rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
      raise Error, "No se pudo conectar con el AI Dictionary: #{e.class}: #{e.message}"
    end

    raise Error, "La búsqueda fue rechazada (refusal): #{parsed.dig('stop_details', 'explanation')}" if parsed['stop_reason'] == 'refusal'
    # el JSON quedó cortado (max_tokens) o no cumplió el schema (schema_enforcement_failed, desde Sonnet 5.6 / Opus 5.6):
    # el texto no sirve, mejor decirlo que fallar al parsearlo
    if %w[max_tokens schema_enforcement_failed].include?(parsed['stop_reason'])
      raise Error.new("Respuesta incompleta (stop_reason #{parsed['stop_reason']})").tap { |e| e.usages = [ parsed['usage'] ].compact }
    end

    text_block = (parsed['content'] || []).find { |block| block['type'] == 'text' }
    raise Error, "Respuesta sin bloque de texto: #{parsed.to_json}" if text_block.nil?

    # JSON válido que no es un objeto (null, una lista) es una respuesta vacía: se repite como las demás
    data = JSON.parse(text_block['text'])
    data = {} unless data.is_a?(Hash)
    # en el orden en que se escribieron, antes de rank_options: cada cuánto la primera ya es exact
    option_fits = DictionaryAnswer.new(data).options.filter_map { |op| op['fit'] }
    data, loose = rank_options(data)
    repaired = AiText.repair(data, languages: languages)
    shown = without_untranslated_form(repaired, context_sentence)
    Result.new(
      shown,
      {
        # "¿cómo digo?": las opciones loose (al final, con ⚠️; rank_options), para /admin/busquedas
        'loose_options' => loose.presence,
        'option_fits' => option_fits.presence,
        # el modelo escapó dos veces o rompió acentos (AiText): se arregló, y /admin/busquedas lo marca
        'repaired_text' => (true if repaired != data),
        'untranslated_form' => (repaired['form_translation'] if shown != repaired),
        # el modelo lo reporta la respuesta, no la config: si algún día hay fallback, queremos el que respondió
        'model' => parsed['model'] || model,
        'stop_reason' => parsed['stop_reason'],
        'seconds' => (Time.current - started_at).round(2),
        'head_seconds' => parsed['head_seconds'],
        # "¿cómo digo?": cuándo salió la primera opción exact (lo primero útil; la cabeza sola no lo
        # es), con el mismo reloj que head_seconds. Sin ella, ninguna se adelantó
        'first_option_seconds' => parsed['first_option_seconds'],
        'usage' => parsed['usage']
      }.compact
    )
  rescue JSON::ParserError => e
    raise Error, "No se pudo parsear la respuesta del AI Dictionary: #{e.message}"
  end

  def self.headers
    { 'x-api-key' => api_key, 'anthropic-version' => ANTHROPIC_VERSION, 'content-type' => 'application/json' }
  end

  def self.post(body)
    response = HTTParty.post(API_URL, timeout: TIMEOUT, headers: headers, body: body.to_json)
    raise Error, "Anthropic API error #{response.code}: #{response.body}" unless response.code == 200

    JSON.parse(response.body)
  end

  # Streaming (SSE): junta el texto y arma un mensaje con la misma forma que el de #post. Los
  # bloques de thinking llegan antes que el texto y se ignoran: la cabeza sale cuando el modelo
  # empieza a escribir la respuesta.
  def self.post_streaming(body, on_head, languages: [])
    started_at = Time.current
    message = { 'content' => [{ 'type' => 'text', 'text' => +'' }], 'usage' => {} }
    text = message['content'][0]['text']
    pending = +''
    error_body = +''
    head = nil
    options = []

    # Sin gzip: Net::HTTP pide gzip por defecto y, si la respuesta viene comprimida, la entrega toda
    # junta al final (medido en el shakedown de tiempos: la cabeza llegaba con la respuesta completa).
    response = HTTParty.post(API_URL, timeout: TIMEOUT, headers: headers.merge('accept-encoding' => 'identity'),
                                      body: body.merge(stream: true).to_json, stream_body: true) do |fragment|
      next error_body << fragment unless fragment.code == 200

      pending << fragment.to_s.gsub("\r\n", "\n")
      while (cut = pending.index("\n\n"))
        event = pending.slice!(0, cut + 2)
        data = event.lines.find { |line| line.start_with?('data:') }&.delete_prefix('data:')&.strip
        next if data.blank?

        payload = JSON.parse(data)
        case payload['type']
        when 'message_start'
          message['model'] = payload.dig('message', 'model')
          message['usage'].merge!(payload.dig('message', 'usage') || {})
        when 'content_block_delta'
          next unless payload.dig('delta', 'type') == 'text_delta'

          text << payload.dig('delta', 'text').to_s
          if head.nil?
            next if (head = parse_head(text, languages: languages)).nil?

            message['head_seconds'] = (Time.current - started_at).round(2)
            on_head.call(head) unless head['detected_case'] == 'native_language'
          end
          next unless head['detected_case'] == 'native_language'

          written = partial_options(text, languages: languages).select { |option| option['fit'] == 'exact' }
          next if written == options || written.size < options.size

          options = written
          message['first_option_seconds'] ||= (Time.current - started_at).round(2)
          on_head.call(rank_options(head.merge('translation_options' => options)).first)
        when 'message_delta'
          message['stop_reason'] = payload.dig('delta', 'stop_reason')
          message['stop_details'] = payload.dig('delta', 'stop_details')
          message['usage'].merge!(payload['usage'] || {})
        when 'error'
          raise Error, "Anthropic API error (stream): #{data}"
        end
      end
    end
    raise Error, "Anthropic API error #{response.code}: #{error_body}" unless response.code == 200

    message
  end

  # A veces el modelo copia un trozo de la oración en form_translation en vez de traducirlo ("he had his
  # car stolen" para "had his car stolen"; prueba del 25/12: 6 de 39 con el prompt de una acepción). Mejor nada que
  # repetirle a alguien lo que no entendió: se vacía. Solo de dos palabras para arriba: una sola puede
  # escribirse igual en los dos idiomas.
  def self.without_untranslated_form(data, context_sentence)
    form, sentence = [ data['form_translation'], context_sentence ].map { |text| text.to_s.downcase.scan(/[[:alnum:]]+/) }
    return data unless form.size > 1 && " #{sentence.join(' ')} ".include?(" #{form.join(' ')} ")

    data.merge('form_translation' => '')
  end

  FIT_ORDER = %w[exact close loose].freeze

  # "¿Cómo digo?": las opciones ordenadas por `fit` (estable: dentro de cada grupo, el orden del modelo),
  # sin repetidas (misma frase: queda la de mejor fit). El modelo decide la primera antes de ver las
  # demás; juzgar cada una por separado y ordenar en código es más fiable que pedirle el orden (Michael,
  # 2026-11-12). Las loose ya no se ocultan: van al final y la vista les pone ⚠️ "puede malinterpretarse"
  # (Michael, 2026-11-28: en dos semanas, 2 de 8 ocultas eran buenas, p. ej. "compensación" para
  # "tradeoff"). Sin `fit` (respuestas viejas) no se toca nada. Devuelve [data, frases loose].
  def self.rank_options(data)
    options = data.is_a?(Hash) ? data['translation_options'] : nil
    options = options.grep(Hash) if options.is_a?(Array)
    return [ data, [] ] unless options.is_a?(Array) && options.any? { |op| op['fit'] }

    ranked = options.each_with_index.sort_by { |op, i| [ FIT_ORDER.index(op['fit']) || 0, i ] }.map(&:first)
                    .uniq { |op| op['target_phrase'].to_s.strip.downcase }
    [ data.merge('translation_options' => ranked), ranked.select { |op| op['fit'] == 'loose' }.map { |op| op['target_phrase'] } ]
  end

  # La cabeza ya está completa cuando el modelo empieza la primera clave que no es de la cabeza:
  # lo anterior, cerrado con "}", es JSON válido. nil mientras no llegue.
  def self.parse_head(text, languages: [])
    cut = text =~ /,\s*"#{OUTPUT_SCHEMA[:properties].keys[HEAD_KEYS.size]}"\s*:/
    return nil if cut.nil?

    head = JSON.parse("#{text[0...cut]}}")
    AiText.repair(head.slice(*HEAD_KEYS), languages: languages) if HEAD_KEYS.all? { |key| head.key?(key) }
  rescue JSON::ParserError
    nil
  end

  # "¿Cómo digo?" a medio escribir: las opciones que ya se pueden mostrar. Las completas, y la que va en
  # camino desde que se sabe su `fit` (frase, traducción y si puede malinterpretarse; las notas llegan
  # después). Una opción es un objeto plano: dentro solo hay llaves en los strings.
  OPTION_OBJECT = /[\s,]*(\{(?:[^{}"]|"(?:[^"\\]|\\.)*+")*+\})/m
  AFTER_FIT = TRANSLATION_OPTION_SCHEMA[:properties].keys.then { |keys| keys[keys.index(:fit) + 1] }

  def self.partial_options(text, languages: [])
    rest = StringScanner.new(text)
    return [] unless rest.skip_until(/"translation_options"\s*:\s*\[/)

    options = []
    options << rest[1] while rest.scan(OPTION_OBJECT)
    writing = rest.scan_until(/(?=,\s*"#{AFTER_FIT}"\s*:)/)
    options << "#{writing.sub(/\A[\s,]*/, '')}}" if writing
    options.map { |option| AiText.repair(JSON.parse(option), languages: languages) }
  rescue JSON::ParserError
    []
  end

  # respuesta enlatada para el ambiente de test (mismo patrón que WebServices.get_parseo)
  def self.test_response(word_or_phrase)
    Result.new(test_data(word_or_phrase), {
                 'model' => 'test-model',
                 'stop_reason' => 'end_turn',
                 'seconds' => 0.0,
                 'usage' => { 'input_tokens' => 100, 'output_tokens' => 200,
                              'cache_creation_input_tokens' => 0, 'cache_read_input_tokens' => 0 }
               })
  end

  # Respuestas reales copiadas de producción (db/preview_answers.json: solo la parte de diccionario,
  # en inglés como nativo), para que la vista previa y el desarrollo sin llave muestren contenido de
  # verdad: líneas largas, etiquetas, región, "Viene de". Cualquier otra palabra: test_response.
  PREVIEW_ANSWERS = Rails.root.join("db/preview_answers.json")

  def self.preview_answer(word_or_phrase)
    key = word_or_phrase.to_s.strip.unicode_normalize(:nfc).downcase
    entry = preview_answers.find { |e| e["forms"].key?(key) } or return nil

    target = entry["target"]
    native = entry["en"]
    t = target.dig("meaning", "target_language_version")
    examples = Array(t["example_sentences"]).each_with_index.map do |ex, i|
      { "sentence" => ex["sentence"], "translation" => Array(native["example_translations"])[i] }
    end
    version = ->(src) {
      { "primary_meaning" => src["primary_meaning"], "contextual_meaning" => nil, "base_meaning" => src["base_meaning"],
        "base_connection" => src["base_connection"], "commonality" => t["commonality"], "example_sentences" => examples.map(&:dup),
        "usage_note" => src["usage_note"].to_s }
    }
    data = {
      "detected_case" => "target_language",
      "analyzed_unit" => (entry["lemma"] if entry["lemma"].include?(" ") && key != entry["lemma"]),
      "lemma" => entry["lemma"], "form_translation" => (entry["forms"][key] if key != entry["lemma"]),
      "short_gloss" => { "disambiguator" => target.dig("short_gloss", "disambiguator"), "translation" => native["gloss_translation"] },
      "frequency_level" => target["frequency_level"], "register" => target["register"], "region" => target["region"],
      "understood_by" => target["understood_by"], "other_language_name" => nil, "translation_options" => nil,
      "brief_meaning" => nil,
      "meaning" => { "target_language_version" => version.(t), "native_language_version" => version.(native) }
    }
    Result.new(data, { "model" => "preview-fixture", "stop_reason" => "end_turn", "seconds" => 0.0,
                       "usage" => { "input_tokens" => 0, "output_tokens" => 0,
                                    "cache_creation_input_tokens" => 0, "cache_read_input_tokens" => 0 } })
  end

  def self.preview_answers
    @preview_answers ||= JSON.parse(File.read(PREVIEW_ANSWERS))["answers"].each do |entry|
      entry["forms"] = entry["forms"].transform_keys { |form| form.unicode_normalize(:nfc).downcase }
    end
  end

  def self.test_data(word_or_phrase)
    {
      'detected_case' => 'target_language',
      'analyzed_unit' => nil,
      'lemma' => word_or_phrase,
      'form_translation' => '',
      'short_gloss' => { 'disambiguator' => '(sentido de prueba)', 'translation' => "test gloss for #{word_or_phrase}" },
      'frequency_level' => 4,
      'register' => ['neutral'],
      'region' => nil,
      'understood_by' => 'almost_all',
      'other_language_name' => nil,
      'translation_options' => nil,
      'brief_meaning' => nil,
      'meaning' => {
        'target_language_version' => {
          'primary_meaning' => 'significado de prueba', 'contextual_meaning' => nil,
          'base_meaning' => nil, 'base_connection' => nil, 'commonality' => 'común',
          'example_sentences' => [{ 'sentence' => 'Oración de ejemplo.', 'translation' => 'Example sentence.' }],
          'usage_note' => ''
        },
        'native_language_version' => {
          'primary_meaning' => 'test meaning', 'contextual_meaning' => nil,
          'base_meaning' => nil, 'base_connection' => nil, 'commonality' => 'común', 'usage_note' => ''
        }
      }
    }
  end
end
