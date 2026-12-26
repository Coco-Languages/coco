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
bin/check-migrations                      # new migration numbers don't clash with main or another open PR (runs in CI)
```

In development without `ANTHROPIC_API_KEY`, `AiDictionary` returns the canned test answer, so the whole flow can be clicked through for free.

## Where code goes (Michael, 2026-12-21)

- `app/models`: domain objects and domain queries, with or without a table. ActiveRecord models, plus plain Ruby objects (POROs) for a thing the app is about or a question about it: `DailyActivity`, `CardHints`, `SearchStats`, `TermSummary`.
- `app/services`: multi-step orchestration and external integrations (anything that calls an AI or another outside service): `DictionaryLookup`, `CaptureSearch`, `AiDictionary`, `SensePicker`, `SenseTranslator`.
- `lib`: reusable algorithms that know nothing about Coco and could be a gem: `Fsrs`.
- Specs mirror the folder (`spec/models`, `spec/services`, `spec/lib`). No other folders or layers (no `queries/`, `presenters/`, base classes) unless Michael asks for one.

## Where the detail lives

**This file holds the rules; `docs/` holds the detail and the why.** Before changing an area, read its doc:

| If you touch | Read |
|---|---|
| Searches, senses, picker, lemmas, entries, rejections, merges | [docs/dictionary-search.md](docs/dictionary-search.md) |
| AI prompts or schema, answer fields, streaming, `AiText`, how an answer is shown | [docs/dictionary-answers.md](docs/dictionary-answers.md) |
| `senses:correct`, `SenseCorrection`, `ai_responses.corrections` | [docs/sense-corrections.md](docs/sense-corrections.md) |
| FSRS, hints, the study queue, how cards are made | [docs/study.md](docs/study.md) |
| Consumir, samples, Inicio, streak, the map | [docs/consumir-and-home.md](docs/consumir-and-home.md) |
| Shared definitions, invitations | [docs/sharing.md](docs/sharing.md) |
| Reports, `SearchTrace`, daily review, `bin/regression`, `bin/compare` | [docs/quality-and-ai-tests.md](docs/quality-and-ai-tests.md) |
| Deploy, env vars, `bin/prod-sql`, Railway previews | [docs/production-and-previews.md](docs/production-and-previews.md) |
| A new language to learn | [docs/adding-a-language.md](docs/adding-a-language.md) |

New detail goes in the area's doc; only a rule that someone could break without opening that doc gets a line here.

## Rules and gotchas

### General

- **Migration numbers come from `bin/rails g migration`, never typed by hand** (since 2026-12-24). Two open PRs both used `20261224000003`: Rails only stores the number, so a database that ran one silently skips the other. CI fails a PR whose number is not a real time or is already used in `main` or another open PR (`bin/check-migrations`). To renumber one that some database may have run: new time, and make `up` do nothing if it's already applied.
- **No `LanguageRole`** (refactored out 2026-10-26). The list and the deck belong to `user_id` + `language_id` (the *target* language of the search). `UserLanguage` is just "my languages" (native, active, `fluency_level`); `user_language.captured_terms` / `.flashcards` are instance-scoped associations (`where(user_id:)` on `language_id`) so creating through them fills both keys. Don't eager-load them.
- **The extension's API still says `language_role_id` / `language_roles`** (old contract). Those are `UserLanguage` ids now. An id that isn't the user's falls back to the active language (the extension remembers it across logins and servers).
- **Web session lasts a year** (`config/initializers/session_store.rb`, `expire_after: 1.year`, renewed on every request). Without it the cookie had no expiry and the iPhone PWA dropped it whenever iOS closed the app. Keep the key `_coco_session` (changing it signs everyone out). The extension's JWT is separate: 1-year `exp` (`ApiToken::EXPIRATION`), fixed from login, not renewed.
- **Sign-up** (`/registro`) is invite-only: it needs `INVITE_CODE` set (compared case-insensitively), and is closed without it. It creates only the user (name, email, password); languages come from `Language::OFFERED` and are created on the fly (no seeds in prod). Full sign-up (phone, Google) is in `coco-hq/BACKLOG.md`.
- **Bienvenida (`OnboardingController`, `Onboarding`, since 2026-12-21; Paco's Bienvenida v4 export, Michael's calls in `coco-hq/decisions.md`):** logged out, `/` goes to the splash `/hola` (other pages still go to `/entrar`). An account with no active `UserLanguage` is sent to `/bienvenida` (`require_onboarding`, HTML only) until it finishes: one page, one step at a time (`onboarding_controller.js`), and picking your native language reloads it in that locale (`?locale=`). The final POST creates the native and active `UserLanguage` (level = `fluency_level`), `users.daily_new_words_goal` and the `locale` cookie ("Coco in the language you learn"). Then `/bienvenida/primera-carta`: "Añadir mi primera carta" turns the story's sample word (`Onboarding::WORDS`, per target language, translations per native) into a real term + phrase card, due now, so it counts for Entender and the streak. Paco's text stays until the editorial pass; no 95 % projection (only daily minutes), no Terms line or password reset yet (BACKLOG). Only es/en/fr as native and en/es as target for now.
- **Production starts empty** (nobody used the old app). `bin/rails import:old_app` (`OLD_DATABASE_URL=...`, empty DB only) can copy the old app's data keeping ids, e.g. for local data.
- **API tokens (`ApiToken`)** keep devise-jwt's shape (HS256, claims `sub` as string, `scp: "user"`, `aud: nil`, `jti`, 1-year `exp` (3 months before 2026-11-04), token in the `Authorization` header) because that's the extension's contract. **Own secret (`JWT_SECRET`), never the old app's `DEVISE_SECRET_KEY`:** user ids differ here, so an old token would log in as someone else. Logout writes `revoked_tokens`.
- **No Solid Cache/Queue/Cable yet:** memory cache, `async` jobs and cable (single process). Add them when there's a second process or real background work.
- V1 model gotchas (`due` horizon = end of day, `set_srs_defaults`, recycling key, `analyzed_unit`) are the same as in `cocomio-languages/CLAUDE.md` › "V1 gotchas"; the code and specs came over unchanged.
- **Column comments:** non-obvious columns are documented as Postgres comments (`comment:` in `schema.rb`, migration `20261029000001`). A new non-obvious column gets one in its own migration (`comment:` on `add_column`, or `change_column_comment`), in Spanish like the code comments.
- **Mirror in the extension:** the level bands and labels in `DictionaryHelper` are mirrored in `coco-extension/render.js`.
- `Components/...` in old comments refers to `cocomio-webapp`; `aidict.css` is that app's `AiDictionary.css`, plus `frame.css` for the mobile frame.
- **Design system (Paco's, since 2026-12-20):** `app/assets/stylesheets/00-tokens.css` (colors, spacing, radii, type as CSS variables) and `02-cc-components.css` (his `cc-*` components) are copies of `coco-hq/design/system/` (source of truth: change it there, then copy). Fonts are self-hosted (`01-fonts.css`, woff2 from @fontsource in `app/assets/fonts`, OFL), never Google Fonts. Icons: `icon("name")` (`ApplicationHelper`) inlines `app/assets/images/icons/*.svg` with `currentColor`. `aidict.css`/`frame.css` use only tokens, no hex colors: a new color goes into the tokens first. Green is for action, progress and focus only; a selected tab or toggle is cream (`--ink`), not green. Study buttons use Anki's colors (Michael, 2026-12-21): Wrong coral, Hard orange (a warning on purpose: remembered with effort), Good green, Easy sky; the one exception to green-only-for-action. New screens use `cc-*` markup from each component's README.

### Dictionary

- **Consulting ≠ capturing.** `DictionaryLookup` answers and writes only dictionary data, never entries, cards or progress; `CaptureSearch` adds the learner's entry. `ai_responses.captured_term_id` can be nil: use the row's own `user_id`, `language_id`, `native_language_id`.
- **Everything about a search uses that search.** Never pick "the first" or "the last" by hand: `CapturedTerm#searches`, `#search_response(id)`, `Flashcard#answer`. New queries over searches start from `AiResponse.searches` (skips rejected ones). Entry ids that come from a client go through `captured_terms.find_surviving(id)`; notes from a form, through `CapturedTerm#edit_note!(text, was:)`.
- **Screens read `AiResponse#answer`, never `response_json`** (a log of what was shown that day; only `/admin/busquedas` and shared definitions read a stored copy). Lists preload `CapturedTerm::WITH_ANSWERS`.
- **Entry matching is strict:** same sense, or same text + `kind` when there's no sense. "¿Qué significa?" and "¿Cómo digo?" are separate entries, by what the AI detected, not the tab.
- **Pick senses from `Sense.live`** (merged ones stay as history). Whoever combines entries locks them first with `CapturedTerm.lock_in_order!`; what a learner writes on an entry must survive in `#keep_from!`.
- **A `SenseTranslation` always matches its sense's exact text.** Write it only through `Sense#translate!`, `Sense#rewrite!` or `SenseTranslator.ensure!`; `update_all`/`update_columns` skip the check.
- **Your own earlier search of a sentence wins;** another learner's rejection never decides for everyone.
- **A sense correction keeps the same idea and the same lemma,** never touches cards the learner edited, and Michael publishes it in production.
- **Prompts are in English,** code comments in Spanish. The order of `OUTPUT_SCHEMA` is the order the model writes: keep the head keys first (`HEAD_KEYS`), and `target_phrase`, `native_translation`, `fit` first in each option. A new text field also goes in `AiDictionary::FIELD_LANGUAGES`; a new required one, in `DictionaryAnswer#missing`.
- **Every parsed AI answer goes through `AiText.repair`.**
- **`register` is a list** (older rows have a string): read it with `Array(...)`.
- **Streaming:** nothing on screen moves when the full answer lands, so anything added to an option or above the list needs its placeholder.
- **Only the page's domain is stored** (`Sense.public_origin`), and nothing from `Sense::PRIVATE_HOSTS`. That list is mirrored in `coco-extension/content.js`: change both.
- **No transparency (cognates):** removed on purpose (Michael). The `captured_terms.transparency` column is unused.
- **Tests:** `SensePicker` always returns none, so stub `SensePicker.pick_sense`; jobs use the `:test` adapter, so call `perform_now`.

### Study and cards

- **`lib/fsrs.rb` is a port of py-fsrs 6.3.2** and `spec/lib/fsrs_spec.rb` must still match it. If the version, `PARAMS`, steps or retention change, bump `Fsrs::SCHEDULER`.
- **The study day starts at 4 am in the user's zone:** use `Fsrs.study_date` / `Fsrs.day_start`, never calendar days.
- **Hints:** never show the word or the learner's own sentence, no AI, and the list must stay deterministic. A hint caps the grade, on the server too (`CardHints.grade`).
- **A card keeps its own sentence and source** (`flashcards.context`, `content_id`, `ai_response_id`). nil means nil: never fall back to the entry's.
- **A card's front and back are its own text:** only its owner or `SenseCorrection` changes them.

### Consumir, Inicio and sharing

- **Reach a content only through the person's library** (`current_user.contents`, `library_content`). Drafts and corrections are private to their `user_contents` row. Never merge identical texts across users.
- **The sentence never travels in the URL;** `word`, `context` and `body` are filtered from logs. The whole `SEARCH_TRAIL` travels with links and forms between search, term and card.
- **A new kind of learning activity** goes in `DailyActivity#activity_sources`. The map shows no numbers yet, on purpose.
- **Sharing** is an experiment behind the home menu: no buttons elsewhere (Michael). A shared definition is frozen, and its link is never an invitation (`Invitation` has its own token).

### Quality and production

- **Run `bin/regression` before merging any prompt or model change** (under $1, no OK needed; it needs `ANTHROPIC_API_KEY`, which cloud sessions don't have, so ask Michael). A new AI bug becomes a case; one that a rule can catch, a flag in `SearchTrace#flags`, which must keep working on plain structs. Other paid runs need Michael's OK.
- **Confirm data bugs yourself with `bin/prod-sql "SELECT ..."`** (read-only). Production writes go through Michael (`bin/prod-console`). A new sensitive column (email, password, token, phone) goes in `ReadonlySql::HIDDEN_COLUMNS`.
- **A new production secret goes in `Coco::PRODUCTION_SECRETS`** and gets sealed in Railway; a new paid API checks `Coco.preview?`.

## Deploy

Railway, with its own Postgres: every push to `main` deploys, and `db:prepare` runs on boot. `bin/prod-console` opens a Rails console in the production container. Env vars and previews: [docs/production-and-previews.md](docs/production-and-previews.md).
