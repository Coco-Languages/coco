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

- **Production shares the old app's Postgres** (`DATABASE_URL` = the `cocomio-languages` database). The tables already exist there, so **never run `db:migrate` / `db:prepare` against production** (the Docker entrypoint doesn't). `db/migrate` only builds the dev/test schema, copied from the old `schema.rb`. Any new column needs a migration in `cocomio-languages` while both apps live, or a decision to cut over first.
- **Passwords:** `users.encrypted_password` is Devise's bcrypt hash; `User` aliases it to `password_digest` for `has_secure_password`. Same passwords work in both apps.
- **API tokens (`ApiToken`)** reproduce devise-jwt's: HS256 with `DEVISE_SECRET_KEY`, claims `sub` (id as string), `scp: "user"`, `aud: nil`, `jti`, 3-month `exp`; logout writes `jwt_blacklists`. With the same secret, tokens are valid in both apps. Spec pins it.
- **One database, no Solid Cache/Queue/Cable:** they need their own tables. Cache is memory, jobs and cable are `async` (single process).
- `captured_terms.contextable_*` point to old-app models that don't exist here; they're stored as plain columns.
- V1 model gotchas (`Flashcard#interval` float, `due` horizon = end of day, `LEARNING_STEP`, `set_srs_defaults`, recycling key, `analyzed_unit`) are the same as in `cocomio-languages/CLAUDE.md` › "V1 gotchas"; the code and specs came over unchanged.
- The study queue is server-side: `due` ordered by `next_action_date`, so an ungraduated card (+10 min) goes behind the ones already due. The old React page reinserted it N cards later in memory.
- **Mirror in the extension:** the level bands and labels in `DictionaryHelper` are mirrored in `coco-extension/render.js`.
- `Components/...` in old comments refers to `cocomio-webapp`; `aidict.css` is that app's `AiDictionary.css`, plus `frame.css` for the mobile frame.

## Deploy

Railway (decided 2026-10-26). `bin/prod-console` opens a Rails console *inside* the production container via `railway ssh` (prod code, env vars and data), unlike the old app's `bin/prod`, which runs local code with `railway run`. Needs: `DATABASE_URL`, `SECRET_KEY_BASE`, `DEVISE_SECRET_KEY` (same as the old app), `ANTHROPIC_API_KEY`. The `Dockerfile` works on Railway, Render, Fly or Kamal.
