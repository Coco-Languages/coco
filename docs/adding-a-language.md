# Adding a target language

A target language is one people learn (searches, senses, cards); UI languages are separate (`config/locales`, see the shared rules). To add one:
1. `Language::OFFERED`: the code and its name, and `Language::ENGLISH_NAMES` for the prompt. The next deploy creates it and loads its forms list (`LemmaList`, michmech lemmatization-lists; check that the list exists for that code).
2. `AiDictionary::SYSTEM_PROMPT` › "LANGUAGE NOTES": its own block, with rules and examples for that language.
3. `Lemma::CLITICS` + `Lemma.stem_variants`: if the language attaches pronouns to the verb (Spanish "dámelo", Italian "dammelo"), add its pronoun regex and what the pronoun changes in the verb (an accent, a doubled consonant). If it doesn't (English, French), leave it out.
4. `Lemma::CHAT_SPELLINGS`: the common chat abbreviations, if any ("q" = que). Keep it short.
5. `Lemma.fold` strips Spanish pronouns from any language's words, which is harmless elsewhere. Check that it still holds for the new language.
6. Add a few seeds and cases for it to `coco-hq/scripts/picker_shakedown.rb` and run it (paid, needs Michael's OK). Also a case or two in `script/regression/cases.yml` (`set: idiomas`) and its line in `common_words.yml`.
7. Mirror anything the extension shows per language (`coco-extension/render.js`).
