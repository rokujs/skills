# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Personal Claude Code skills. Each top-level folder is one skill (`<name>/SKILL.md`, with optional `<name>/evals/` and `<name>/scripts/`). It is all Markdown and YAML, except for the PowerShell script in `mutacion/scripts/`: there is no build, lint or unit-test step.

`mutar.ps1` has to stay in UTF-8 with BOM; without it, Windows PowerShell 5.1 misreads its accented text.

## Source vs. installed copy

The repo is meant to be cloned directly as `~/.claude/skills`. On a machine where you develop in another checkout, that folder is a separate clone, so edits here have no effect on Claude Code until they are pushed to `main` and pulled there:

```powershell
git -C "$env:USERPROFILE\.claude\skills" pull
```

Skills load at session start, so test changes in a new session. Because the repo root is the skills folder, any top-level folder with a `SKILL.md` becomes a live skill.

## Evals

Cases use the `claude plugin eval` format: `evals/<case>/` holds `prompt.md` (frontmatter and prompt), `case.yaml` (expected outcome) and `graders/*.md` (one LLM-judged criterion per file).

Don't run the suite on the skill folder in place. The skills have no plugin manifest, and eval runs don't load personal skills from `~/.claude/skills`, so the skill under test would not be loaded. Stage a copy with a manifest outside the repo:

```powershell
$skill = "plan-model-split"
$stage = Join-Path $env:TEMP "skill-evals\$skill"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force "$stage\.claude-plugin" | Out-Null
Copy-Item -Recurse "$skill\*" $stage
"{`"name`":`"$skill`",`"version`":`"0.0.0`",`"description`":`"eval staging`"}" | Out-File -Encoding ascii "$stage\.claude-plugin\plugin.json"

# Whole suite: 3 runs per case, with and without the skill
claude plugin eval $stage --no-publish --allow-tools Write

# One case, one run, no baseline
claude plugin eval $stage --case plan-bug-concurrencia --runs 1 --ablation none --no-publish --allow-tools Write
```

- The first run in a staged directory asks to trust it, so run it in an interactive terminal (or have the user approve passing `--trust-plugin`).
- Add `--model haiku` or `--model sonnet` to pick the model under test. The `ejecutar-*` prompts state which session model to assume, so they don't depend on it.
- The `ejecutar-*` prompts forbid launching subagents, so their graders must judge the calls described in `ejecucion.md`, not real Agent calls.
- `ejecutar-plan-agrupando` names the skill, so it tests behaviour only; the other cases also test whether the skill triggers on its own.
- Runs call real models and cost usage. Without `--no-publish`, the HTML report is published to claude.ai.
- `Write` must be granted on the command line even though `prompt.md` lists it; `ejecutar-plan-delegando` needs it to write `ejecucion.md`.

## Keeping things in sync

A behaviour change in a `SKILL.md` body usually also touches:

- its frontmatter `description`, which decides when the skill triggers. It is unquoted YAML, so it must not contain a colon followed by a space; `claude plugin validate` does not catch that;
- the skill's row in the `README.md` table;
- the `expected_outcome` and graders of the affected cases. For `plan-model-split`, these check literal output such as the `Reparto:` line and the model/effort tag on each step.

## Language

`README.md`, commit messages and eval prompts are in Spanish. `SKILL.md`, `expected_outcome` and graders are in English.
