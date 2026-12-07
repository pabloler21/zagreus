# Intro

Zagreus is an open-source (Apache 2.0), local-first app for Android and iOS that films one set of a gym exercise, counts the reps, scores each one, flags concrete technique errors and recommends what to fix. Pose, rules and history run on the phone; the LLM coach uses each user's own API key (bring your own key), so there is no central service and no user data on anyone's server. It is a solo project by Pablo, built in gated phases: Phase 0 validates the analysis in plain Python before any app exists.

**Current state (2026-12-03):** Phase 0, not started. Work only on the current phase; a phase closes when its gate is met and Pablo confirms it. Update this line when the phase changes.

# Documentation

- `docs/plan.md`: the phased plan. Source of truth for scope, stack, phases, gates, budget and risks. Stack decisions are made: implement them, do not reopen them.
- `design/`: the Zagreus design system (visual direction "Ícor"). Start at `design/README.md` (copy rules, colour, type, layout, motion, icons). Tokens in `design/tokens.css` / `design/tokens.json` / `design/api/tokens.md`; one folder per component in `design/components/` with a README and an HTML preview; brand assets in `design/assets/`; fonts in `design/fonts/`.
  - **Source of truth: the landing page repo `zagreus-web-page`** (Astro, deployed on Vercel), where the system was finalised. Everything in `design/` must match it file for file: `design/README.md` = `docs/ui/design-system.md`, `design/components/*` = `docs/ui/components/*`, `design/tokens.css` and `design/components/bundle.css` = `src/styles/`, `design/fonts/` = `src/styles/fonts/`, `design/assets/Brand|Patterns` = `src/assets/brand|patterns`. Copy from there verbatim; do not edit design here. Relative links in `design/README.md` (`../superpowers/specs/...`) point into that repo.
  - Its "Changes for the landing page" section wins over the generated export files (`tokens.css`, `tokens.json`, `api/`, component READMEs), which still say Big Shoulders Display and a `marble` landing page.

# Code structure

Only what exists today is real; the rest is the target layout from `docs/plan.md`, created when its phase starts.

```
analysis/   Python: pose, angles, rep segmentation, rule engine, reports (Phase 0)
rules/      Per-exercise rules in YAML, shared by Python and Dart (Phase 0)
eval/       Golden set (labels + keypoints) and evaluation scripts (Phase 0)
server/     FastAPI + worker + Postgres (Phases 1-2); sync backend (Phase 4)
app/        Flutter app (from Phase 1a)
deploy/     Docker Compose, Helm chart, Terraform (Phase 4)
docs/       Plan and longer docs
design/     Design system (exists)
```

Python is one uv project at the repo root (`pyproject.toml`, `uv.lock`, Python pinned in `.python-version`).

# CI

None yet. It arrives in Phase 2: GitHub Actions runs tests and the golden-set evaluation on every PR and blocks the merge if detection gets worse. From Phase 3 it also checks that the Python and Dart rule interpreters give the same result on the golden set (parity). Details: `docs/plan.md`, sections "Fase 2" and "Fase 3".

# Deploy

None in Phase 0 (local scripts only). Phases 1-2: private server with Docker Compose + Caddy (HTTPS), API subdomain DNS-only (no Cloudflare proxy: it cuts uploads over 100 MB). Phase 3+: the app is distributed as an APK on GitHub Releases. Phase 4: optional sync backend via Compose and a Helm chart; Pablo's demo instance via Terraform + k3s/OKE + Argo CD from images in GHCR.

# Commands

Shell is Git Bash on Windows.

```bash
uv sync                          # create/update .venv from uv.lock
uv add <pkg>                     # add a runtime dependency (ask first, see Constraints)
uv add --dev <pkg>               # add a dev dependency
uv run pytest                    # run tests (exit code 5 = no tests collected)
uv run ruff format .             # format
uv run ruff check --fix .        # lint
uv run python -m <module>        # run a script inside the env
```

# Conventions

- Code, identifiers, commits and code comments in English. Explanations to Pablo in Spanish.
- Pablo knows Python and FastAPI. He is learning Dart, Flutter, Terraform and Kubernetes: explain every new step with those tools.
- Commits and pushes use this repo's local git identity: `pabloo.ale1111@gmail.com`. Before committing, check that `git config --local user.email` prints it; if not, set it with `git config --local`. The global config holds the work email (`plerner@safewsec.com`), which never goes into this repo. Never change the global config and never pass `--author`.
- Rule thresholds live in YAML under `rules/`, never in code. The same YAML is read by Python and later by Dart.
- Use the real timestamp of each frame, not the frame index.
- Error ids (`elbow_forward`, ...) stay in code, logs and JSON reports. The UI names errors in plain words.
- UI copy follows `design/README.md`: Rioplatense Spanish with voseo, sentence case, concrete numbers ("Reps 07 · 09 · Δ 18°"), scores with one decimal and a point (`7.8`), rep numbers with two digits (`07`), no exclamation marks, no emoji.
- UI uses design tokens only, never raw values. The app and the landing page both use the `night` theme; `marble` stays in the tokens but nothing uses it. No hue, no shadows, no glows or rays; state is shown by shape and weight.
- Fonts: display is Coelacanth Display (`design/fonts/CoelacanthDisplay-{Semibold,Bold}.woff2`, SIL OFL 1.1), registered in the export's weight slots: 300 = Semibold (`score-xl`, `display-1`, `display-2`), 500 = Bold (`heading`, `title`, wordmark). Always lining figures. Sans is Instrument Sans, mono is DM Mono. Big Shoulders Display is no longer used.
- Icons: Tabler Icons, outline only.

# Constraints

- Do not work ahead of the current phase.
- Do not add technologies, libraries or services that are not in `docs/plan.md` without asking Pablo first.
- Never commit videos (raw or processed). They live on local disk or private R2. Only labels and keypoints go to the repo.
- Never commit secrets or API keys. In the app, the user's key goes to Keystore/Keychain and straight to the provider, never through a server of ours.
- Never promise injury prevention and never give medical advice, in code, README, releases or store copy. Use the fixed `ConsentSheet` wording.
- Never say the app is in a store before it is.
- Do not use the global git identity in this repo and do not modify `git config --global`.
- No stock photos of people training, no AI-generated images of real-looking people, no colour photography, no images from games (Hades included), in any asset. AI-generated statues (stone or bronze, never a realistic person) are allowed if Pablo approves them. Record every image's source and licence next to the file.
