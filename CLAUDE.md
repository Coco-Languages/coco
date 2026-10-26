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
- **Mirror in the extension:** the level bands and labels in `DictionaryHelper` are mirrored in `coco-extension/render.js`.
- `Components/...` in old comments refers to `cocomio-webapp`; `aidict.css` is that app's `AiDictionary.css`, plus `frame.css` for the mobile frame.

## Deploy

Railway (decided 2026-10-26), with its own Postgres; `db:prepare` runs on boot (Docker entrypoint). `bin/prod-console` opens a Rails console *inside* the production container via `railway ssh` (prod code, env vars and data), unlike the old app's `bin/prod`, which runs local code with `railway run`. Needs: `DATABASE_URL`, `SECRET_KEY_BASE`, `JWT_SECRET` (new, from `bin/rails secret`), `ANTHROPIC_API_KEY`, `INVITE_CODE`. Kamal files from `rails new` are kept in case we move to our own server.
