# CLAUDE.md

## Shared rules

@../coco-hq/CLAUDE.md

The shared rules live in `coco-hq/CLAUDE.md`, imported above; coco-hq sits next to this repo. If it didn't load, read `../coco-hq/CLAUDE.md` first (in the cloud, add coco-hq to the session).

## What this is

The V1 rebuilt in Rails 8 + Hotwire (decided 2026-10-26, see `coco-hq/decisions.md`): capture → list → deck, as an iPhone home-screen PWA. It replaces the V1 zone of `cocomio-languages` (API) and `cocomio-webapp` (React) in one app. Only the V1: no Spotify, outputs, inbox or the legacy `Item` SRS.

Two doors, same services:
- **Web (HTML, Turbo + Stimulus, importmap, no build):** `SearchesController` (`/`), `TermsController` (`/lista`, `/terminos/:id`), `CardsController`, `StudyController` (`/estudiar`), `LevelsController`. Cookie session (`session[:user_id]`).
- **JSON API for the Chrome extension** (`app/controllers/api/`): **same routes, params and responses as the old app**, so `coco-extension` works by just pointing "Servidores" here. Change the contract only together with the extension.

## Commands

```bash
bin/rails db:create db:migrate db:seed   # dev user: dev@coco.test / cocococo
bin/dev                                   # or bin/rails server
bin/rspec                                 # all specs (~2 s)
```

In development without `ANTHROPIC_API_KEY`, `AiDictionary` returns the canned test answer, so the whole flow can be clicked through for free.

## Gotchas

- **No `LanguageRole`** (refactored out 2026-10-26). The list and the deck belong to `user_id` + `language_id` (the *target* language of the search). `UserLanguage` is just "my languages" (native, active, `fluency_level`); `user_language.captured_terms` / `.flashcards` are instance-scoped associations (`where(user_id:)` on `language_id`) so creating through them fills both keys. Don't eager-load them.
- **The extension's API still says `language_role_id` / `language_roles`** (old contract). Those are `UserLanguage` ids now. An id that isn't the user's falls back to the active language (the extension remembers it across logins and servers).
- **Sign-up** (`/registro`) is invite-only: it needs `INVITE_CODE` set, and is closed without it. It creates the user plus a native and an active `UserLanguage`; languages come from `Language::OFFERED` and are created on the fly (no seeds in prod). Full sign-up (phone, Google) is in `coco-hq/BACKLOG.md`.
- **Production starts empty** (nobody used the old app). `bin/rails import:old_app` (`OLD_DATABASE_URL=...`, empty DB only) can copy the old app's data keeping ids, e.g. for local data.
- **API tokens (`ApiToken`)** keep devise-jwt's shape (HS256, claims `sub` as string, `scp: "user"`, `aud: nil`, `jti`, 3-month `exp`, token in the `Authorization` header) because that's the extension's contract. **Own secret (`JWT_SECRET`), never the old app's `DEVISE_SECRET_KEY`:** user ids differ here, so an old token would log in as someone else. Logout writes `revoked_tokens`.
- **No Solid Cache/Queue/Cable yet:** memory cache, `async` jobs and cable (single process). Add them when there's a second process or real background work.
- V1 model gotchas (`Flashcard#interval` float, `due` horizon = end of day, `LEARNING_STEP`, `set_srs_defaults`, recycling key, `analyzed_unit`) are the same as in `cocomio-languages/CLAUDE.md` › "V1 gotchas"; the code and specs came over unchanged.
- The study queue is server-side: `due` ordered by `next_action_date`, so an ungraduated card (+10 min) goes behind the ones already due. The old React page reinserted it N cards later in memory.
- **Word senses (`Sense`, `SenseExample`, `SenseTranslation`, `SensePicker`)**: the dictionary grows by sense (design in `coco-hq/docs/diccionario-por-acepciones.md`). Order in `CaptureSearch`: exact recycle (same word + sentence) → `SensePicker` (Haiku 5.5, thinking off, picks among the candidate senses, or 0) → full `AiDictionary` call. Senses are global (not per user, not per native language); a `CapturedTerm` points to one, so "banco" seat/bank are two list entries, but only when the picker actually said "none" (`picker_choice == 0`): without a picker answer (no sentence, no candidates, error, test env) the entry is still deduped by text. No sentence ⇒ no sense recorded. "¿Cómo digo?" searches never touch senses. `SensePicker` never raises (any error = "none"); in tests it always returns none, so stub `SensePicker.pick` (return `picker_candidates` ids in the meta, or the late picker runs again). Reused answers drop `contextual_meaning`/`relation_to_primary` (they explained another sentence). Other users' examples show only when they have a `context_url`, which is stored as the http(s) origin only and is dropped for private sites (`Sense::PRIVATE_HOSTS`: mail, chats, docs, AIs). Answers from a reused sense are never recycled (`reused_sense`), and a new sense is recorded only when it's known to be new (no senses for the lemma, picker said 0, or a rejection). "¿No es este sentido?" = `SenseRejection`. Every new sense enqueues `SenseDedupeJob` (async, after the answer is shown): the dedupe model (`SensePicker.same_sense`, Sonnet 5.5 by default, `SENSE_DEDUPE_MODEL`) compares it with older senses of the *same lemma* (after a rejection, the rejected sense is marked with its sentence and only merged into if the user was clearly wrong) and, on a match, `Sense#merge_into!` moves examples, translations, entries (folding a user's two entries into the older one) and `ai_responses.meta.sense_id`. The duplicate is **not deleted**: it stays as history with `merged_into_id`, `merged_at` and `merge_meta` (model, choice, candidates, rejected sense). Anything that picks senses uses `Sense.live`; history = `Sense.where.not(merged_into_id: nil)`. Any error = no merge. Tests use the `:test` job adapter: call `perform_now`.
- **Lemmas (`Lemma`, `Inflection`)**: senses hang from a lemma ("correr", "echar de menos"); forms reach it through `inflections` (form → lemma, one form can have several: "fui" → ir, ser). Candidates (`Lemma.possible_for`) = the form's inflections + the form itself as a lemma ("como" → comer, como) + locution lemmas containing any of them as a whole word, kept only if all their other words (or forms of them, "darse" also as "dar") are in the sentence, so "de" doesn't drag in every locution. The full call returns `lemma` (null for a whole sentence or free fragment: no lemma, no sense, the entry is what was selected); `CaptureSearch#learn_lemma` creates it and learns the pair (`source: "ai"`). If that lemma has senses the picker didn't see (a form not yet linked), the picker runs again after the full call (`late_picker_*` in meta) so no duplicate is born. The list entry is the lemma (`CapturedTerm.term`) with the seen form in `form`: "correr (corriste)", and the extension shows the same. Seeded from michmech lemmatization-lists (ODbL, `LemmaList`): `lemmas:import` in the Docker entrypoint (a separate background process, not Puma) for languages with no `lemmas_imported_at`, so a language created at sign-up gets its list on the next deploy. Spanish = ~500k forms, ~100 s, ~100 MB. In dev run `bin/rails lemmas:import` by hand (optional: without it the AI fills the lemma).
- **One sense per target language, translations per native (`SenseTranslation`)**: a sense has no native language; each translation is the full answer for that native (`data`, same shape as an AI Dictionary answer). `Sense#data` is the answer it was born with, and the picker reads only its target-language part (`#description`). Picking a sense with no translation for your native ⇒ `SenseTranslator` (Haiku, thinking off) translates the gloss, the meaning and the example translations from the target-language part and copies the rest; in test and in dev without an API key it returns canned `[fr] ...` text. If it fails, the full call runs and its answer becomes that translation (no new sense).
- **No transparency (cognates)** since 2026-10-26 (Michael): out of the prompt, the schema and `CaptureVerdict` (no more `no_card` verdict). The `captured_terms.transparency` column stays, unused.
- **AI prompts are in English** (since 2026-10-27; `AiDictionary`, `SensePicker`, `SenseTranslator`). Language-specific rules and examples live in the "LANGUAGE NOTES" block at the end of `AiDictionary::SYSTEM_PROMPT` (Spanish, English, French): a new target language gets its own block there. Code comments stay in Spanish.
- **Mirror in the extension:** the level bands and labels in `DictionaryHelper` are mirrored in `coco-extension/render.js`.
- `Components/...` in old comments refers to `cocomio-webapp`; `aidict.css` is that app's `AiDictionary.css`, plus `frame.css` for the mobile frame.

## Deploy

Railway (decided 2026-10-26), with its own Postgres; `db:prepare` runs on boot (Docker entrypoint). `bin/prod-console` opens a Rails console *inside* the production container via `railway ssh` (prod code, env vars and data), unlike the old app's `bin/prod`, which runs local code with `railway run`. Needs: `DATABASE_URL`, `SECRET_KEY_BASE`, `JWT_SECRET` (new, from `bin/rails secret`), `ANTHROPIC_API_KEY`, `INVITE_CODE`. Kamal files from `rails new` are kept in case we move to our own server.
