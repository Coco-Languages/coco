# Experimento 3 (Michael, 25/12): definir con la regla nueva de qué es un sentido (coco-hq/docs/que-es-un-sentido.md).
# Las dos parten de B ("traduccion-interpretacion") y van en la misma llamada:
#
#   sentido-amplio   (B2)  B con las instrucciones de definir reescritas. Mismos campos y mismo orden
#   usos-primero     (B3)  B2, y antes de la seña la IA escribe otros usos de la misma idea (o ninguno)
#
# B2 reemplaza, no agrega: las reglas viejas de un sentido salen enteras y todo lo demás del prompt queda igual.
module Orders
  # Cambia un pedazo del prompt por otro; si el original cambió y ya no está, avisa
  def self.replace(prompt, old, new)
    raise ArgumentError, "El prompt ya no trae #{old.lines.first.strip.inspect}" unless prompt.scan(old).one?

    prompt.sub(old) { new }
  end

  # De "from" (incluido) a "to" (sin incluir)
  def self.replace_between(prompt, from, to, new)
    raise ArgumentError, "El prompt ya no trae #{from.inspect} o #{to.inspect}" unless [ from, to ].all? { |anchor| prompt.scan(anchor).one? }

    replace(prompt, prompt[/#{Regexp.escape(from)}.*?(?=#{Regexp.escape(to)})/m], new)
  end

  # En vez de "ONE SENSE PER ENTRY" y "WHAT IT MEANS IS NOT HOW IT IS OFTEN USED"
  ONE_SENSE = <<~PROMPT.indent(3)
    ONE SENSE PER ENTRY, AS BROAD AS IT STAYS PRECISE. The disambiguator, the
    translation, primary_meaning and every example are about ONE idea: the one behind
    this sentence. Give it the broadest natural definition that is still precise, so
    that the learner also understands the word's related uses. Too narrow is as wrong
    as too broad.
    - Same sense: one plain definition covers both uses without getting vague or
      allowing wrong ones. To "lose" your keys or your job is to stop having something.
      A new subject, object or translation is not a new sense. When in doubt, one sense.
    - Another sense: knowing one use doesn't help with the other ("lose" a match).
      Leave it out: it gets its own entry. Never join two ideas ("It can also mean..."),
      and never illustrate a figurative sense with literal examples or the other way
      round ("harbor a grudge": no ships).
    The disambiguator and primary_meaning say only what is always true of this sense:
    - Not what is merely common around it: leave it out, or mark it in primary_meaning
      ("often ..."). "Cause" is to make something happen, not something bad ("cause a
      smile"). A judgement that is always there IS the meaning ("brag": to talk about
      yourself with too much pride).
    - Not what happens only in this sentence: who, which thing, where.
    Some words really are narrow: define them exactly, don't stretch them.
  PROMPT

  BROAD_SENSE = lambda do |prompt|
    prompt = replace_between(prompt, "   ONE SENSE PER ENTRY.", "   - primary_meaning:", ONE_SENSE)
    # "general", "para cualquier oración" y "la misma idea" ya están arriba; queda lo que es solo de este campo
    prompt = replace_between(prompt, "   - primary_meaning:", "     Define it by what it means, not by the grammar", <<~PROMPT.indent(3))
      - primary_meaning: this sense, explained for any sentence that uses it, no wider
        and no narrower than the disambiguator ("banco" in "me senté en el banco del
        parque": a long seat for several people, NOT the financial institution). It is
        saved as this sense's definition and reused. One or two short sentences, like a
        learner's dictionary, without the usage notes that other fields already carry
        (register, region, examples).
    PROMPT
    # la seña se define por la idea, no por lo que la separa de otras
    prompt = replace(prompt, "a very short monolingual hint IN THE TERM'S LANGUAGE that\n      tells this sense apart from the others.",
                     "a very short monolingual hint IN THE TERM'S LANGUAGE for\n      the whole sense, not one of its uses.")
    # la oración dice qué idea es; no hasta dónde llega
    replace(prompt, "native language, and the lemma's gloss, definition and examples generalize this\n   meaning and no other.",
            "native language, and the lemma's gloss, definition and examples are about the\n   idea behind it.")
  end

  # Solo en B3. Sin ejemplos, para no decirle a la IA cuántos se esperan
  RELATED_USES = <<~PROMPT.indent(3)
    RELATED_USES. Up to 3 very short phrases in the target language where the lemma
    has this same sense, as different from this sentence as they naturally get. Working
    material, not shown to the learner: the disambiguator and primary_meaning must fit
    them all. An empty list if the sense is too narrow or plain to have any worth
    listing, or if lemma is null: never fill it up, nor use another sense.

  PROMPT

  b = ALL.fetch("traduccion-interpretacion")
  languages = ->(fields) {
    ->(search) {
      target = Language.english_name(search[:target_language])
      "#{fields} written in #{target}." unless AiDictionary::FIELD_LANGUAGES_SKIPPED.include?(target)
    }
  }
  define "sentido-amplio", schema: b.schema, prompt: ->(text) { BROAD_SENSE.call(b.prompt.call(text)) },
    message: b.message, phrase: b.phrase, option: b.option

  before_hint = b.schema[:properties].keys.take_while { |k| k != :short_gloss }.map(&:to_s)
  define "usos-primero",
    schema: reorder(b.schema, before_hint + %w[related_uses short_gloss], add: { related_uses: { type: "array", items: { type: "string" } } }),
    prompt: ->(text) { insert(ALL["sentido-amplio"].prompt.call(text), "3. If it is in the NATIVE language", RELATED_USES) },
    message: languages.call("sentence_meaning and related_uses are"), phrase: b.phrase, option: b.option
end
