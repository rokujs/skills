---
name: mutacion
description: Mutation testing for Kotlin or Java projects built with Gradle, Android included — introduces small, realistic bugs into the pure logic (changing < to <=, dropping a condition, shifting a limit), runs the JVM tests against each one and reports which mutants survive, that is, which behaviour no test verifies, along with the concrete test case that is missing. Use it whenever the user wants to know whether their tests really prove anything, asks to break the code or the tests on purpose to check them ("romper el código", "romper los tests"), mentions mutants, mutation testing, PIT/pitest, or the quality or strength of the tests, or wants to go beyond coverage (Kover, JaCoCo) for a file, a package or their branch's diff, even if they don't say "mutation testing".
---

# Mutation testing

Coverage says which lines ran during the tests, not whether any test checked their result. Mutation testing measures
that: introduce a small bug (a **mutant**) and run the tests. If one fails, the mutant **dies** (good). If they all
pass, it **survives**: that behaviour can break without anyone noticing.

Automatic tools (PIT) don't always fit: the official Gradle plugin doesn't support Android modules, and on Kotlin they
produce a lot of noise about code the compiler adds. Here you pick the mutants by reading the code, as a reviewer with
bad intentions would, and `scripts/mutar.ps1` does the mechanical part: it applies each mutant, runs the tests,
restores the file and classifies the result.

The script is PowerShell; it needs Windows and a project with `gradlew.bat`. Its messages and states are in Spanish.

## 1. Scope

Whatever the user asks for: a file, a class, a package or the branch's diff (`git diff <main branch>...HEAD`, in which
case only the changed lines are mutated). If they don't say, ask, or propose the most critical logic file of the
change in progress.

First read the project's `CLAUDE.md`, if there is one: its rules on tests, language, commits and scripts win over the
examples here.

Only **pure logic with JVM tests** is worth mutating: calculations, rules, validations, conversions, state machines,
repositories tested with fakes. Don't mutate UI (`@Composable`, views), framework wiring, generated code or whatever
coverage excludes: it has no tests, so all its mutants would survive and tell you nothing new.

If the project measures coverage (Kover, JaCoCo), check the file's coverage before designing mutants. A line no test
runs is already a known gap: list it in the report as **not covered** and don't spend mutants on it.

## 2. Model and effort

Running the script costs no tokens while it waits. The expensive part is judgement: picking mutants that imitate real
bugs, and deciding whether a survivor is equivalent or a real gap by working out by hand what the original and the
mutant return. That judgement fails more often on difficult code, so the model and effort depend on the area:

| Area | Model | Effort |
|---|---|---|
| Concurrency or coroutines, memory management and caches, numeric or signal processing, delicate state machines | `opus` | `high` |
| The rest of the pure logic: rules, filters, formats, conversions, simple repositories | `sonnet` | `medium` |
| Re-running survivors with `-Ids` after adding tests | the session's | — |

If the project's `CLAUDE.md` defines its own areas per model, use those. Haiku doesn't work here: it tends to pick
trivial mutants and to call real gaps equivalent, which is exactly the part that makes the review worth doing. If the
scope mixes areas, group the files by area; each group gets its model.

**Where each group runs.** If this session's model is the one the group needs, do it here. Otherwise delegate it to a
subagent with the Agent tool (`subagent_type: "general-purpose"`, with the table's `model` and `effort`). The brief
includes:

- the absolute path of this skill's `SKILL.md` and the instruction to follow sections 3 to 8, without the final
  question: its last message is the report;
- the group's files and the test classes that cover them;
- the rules: it writes only the mutants file; it doesn't edit the source code, because the script mutates and restores
  it, and doesn't add tests; it doesn't commit; when it finishes it checks with `git status --porcelain` that no file
  was left mutated; plus whatever applies from the project's `CLAUDE.md`.

**Never two runs at once.** They share the backup, the `build/mutacion/` folder and Gradle's results, so groups go one
after another even when each has its own subagent (the script refuses to start if another run is active). While a run
is in progress, don't build the project either.

A subagent's report doesn't reach the user. Review it before presenting it: check that `git status` is still clean and
that at least one real gap holds up when you read the code. Then merge it with the other groups' reports and present
it yourself.

## 3. Read the code and its tests

Read the target file and its test class (usually `src/test/.../<Name>Test.kt` or `.java`; use Grep to find others that
use it). Understand what each function promises, according to its documentation, and which cases the tests already
cover. That tells you where to look: the limits and branches that no test comes close to are the best candidates.

## 4. Design the mutants

Each mutant is **a single change** that simulates a mistake someone could really make. Aim where bugs live:
conditions, limits, arithmetic, effects that could be forgotten and return values. Between 10 and 25 per file is
usually enough; one mutant per distinct behaviour, not ten variants of the same `<`.

| Family | Examples (Kotlin; in Java, their equivalents) |
|---|---|
| Relational limit | `<` ↔ `<=`, `>` ↔ `>=`, `coerceIn(a, b)` → `coerceIn(a, b - 1)` |
| Negated condition | `==` ↔ `!=`, `in` ↔ `!in`, `isEmpty()` ↔ `isNotEmpty()`, `any` ↔ `all`, `&&` ↔ `\|\|`, dropping a `!` |
| Constant | `0` → `1`, `n` → `n + 1` / `n - 1`, `true` ↔ `false` |
| Arithmetic | `+` ↔ `-`, `*` ↔ `/`, `% n` → `* n`, `x - 1` → `x`, a coefficient's sign |
| Range and indices | `until` ↔ `..`, `i + 1` → `i`, `first()` ↔ `last()`, `take(n)` ↔ `drop(n)`, `minOf` ↔ `maxOf` |
| Dropped effect | deleting `total += price`, a `remove(...)`, a `close()`, an `emit(...)` |
| Return value | `return emptyList()`, `return null`, `return 0`, returning the argument untransformed |
| Kotlin | changing the value of `?: x`, deleting a `when` branch, `filter` ↔ `filterNot`, `sortedBy` ↔ `sortedByDescending`, `continue` ↔ `break` |

Avoid mutants that add nothing:

- **Equivalent** ones: changes that alter no observable behaviour (e.g. tightening a guard the rest of the code
  already covers). If you can see in advance that one is equivalent, leave it out; if in doubt, include it and reason
  about it in the analysis.
- Ones that **don't compile**: the script marks them `no compila` and they don't count, but they waste time.
- Ones that touch comments, logs, UI text or names.

In concurrent code, mutate the decision logic (counters, release conditions), not the dispatchers or the
synchronization; a mutant that opens a race can pass or fail at random and tells you nothing reliable.

## 5. Write the mutants file

Write it to `build/mutacion/mutantes.json`, at the root of the Gradle project and in UTF-8. First check with
`git check-ignore build/mutacion/x` that git ignores that folder; if it doesn't, save the file outside the repo, pass
it with `-Mutantes`, and tell the user the results will still be left in `build/mutacion/`.

```json
{
  "modulo": "app",
  "tarea": "testDebugUnitTest",
  "pruebas": ["com.example.shop.DiscountTest"],
  "mutantes": [
    {
      "id": "M1",
      "archivo": "app/src/main/java/com/example/shop/Discount.kt",
      "linea": 12,
      "buscar": "total >= minimum",
      "reemplazo": "total > minimum",
      "descripcion": "a purchase for exactly the minimum amount gets no discount"
    }
  ]
}
```

- `modulo`: Gradle module with the tests (`app`, `core:data`). Omit it if the project has no modules.
- `tarea`: test task. Defaults to `test`; in Android modules it is usually `testDebugUnitTest`.
- `pruebas`: Gradle `--tests` filters, normally the direct test class. A mutant can carry its own `pruebas` if another
  class covers it. Without any filter, every mutant runs the module's whole suite.
- `id`: unique, made of letters, digits, dots or hyphens; it names the mutant's output file.
- `archivo`: path relative to the root of the Gradle project.
- `linea` + `buscar`: the text must appear **exactly once** starting on that line (otherwise the mutant is marked
  `no aplica`). Copy `buscar` verbatim from the file, with enough context to make it unique. Without `linea`, it must
  be unique in the whole file. Prefer one-line mutants: that way the file's line endings don't matter.
- To delete an effect, `reemplazo` can be empty or a comment such as `/* mutado */`, as long as it compiles.
- `descripcion`: the bug it simulates, in terms of behaviour and in the user's language. It is what the user will read.

## 6. Run

From the project folder, using the path of this skill's folder. If it is installed as a user skill:

```powershell
& "$env:USERPROFILE\.claude\skills\mutacion\scripts\mutar.ps1"
```

Each mutant takes an incremental build plus its tests: a few seconds in a small project with a warm daemon, more with
heavy test classes. If you expect the run to take more than a couple of minutes, launch it with `run_in_background`
and wait for the notification: a foreground call that hits its time limit cuts the run short. While it runs, don't
edit the files it is mutating.

What the script does:

1. Runs the tests without mutating anything. If they fail, it stops: no result would mean anything.
2. For each mutant, backs up the original in `build/mutacion/`, applies the change, runs the filtered tests and
   **always** restores the original, even if something fails. If a run hangs (an infinite loop caused by the mutant),
   it kills it, stops the Gradle daemons and counts the mutant as dead.
3. Re-runs the survivors with **all** the module's tests, because another test class might kill them (`-SinConfirmar`
   skips this). If that suite already fails without mutating, it can't tell who killed what, so it leaves the
   survivors as they are, with `sin confirmar` in `detalle`. Tests in other modules are not run: if one uses the
   mutated code, take it into account in the analysis.

Results are saved after every mutant in `build/mutacion/resultado.json`. `-Ids M3,M7` repeats only those mutants and
writes to `resultado-ids.json`, so the full result is kept.

| State | Meaning |
|---|---|
| `muerto` | Killed; `fallidas` lists the tests that failed. With `(suite completa)`, only step 3 killed it. |
| `muerto (colgado)` | The run exceeded the time limit. If the code has no loop or wait to hang on, repeat it with a higher `-TiempoMinimo`. |
| `sobrevive` | Every test passed. |
| `no compila` | The change breaks the build. |
| `no aplica` | It was not run; `detalle` says why. Fix the JSON and repeat it with `-Ids`. |
| `error` | Gradle failed with no failed tests. Look at `build/mutacion/salidas/<id>.txt`; if the mutant crashed the test process, count it as dead. |

When it finishes, check that the code is intact: `git status --porcelain` must not show the mutated files (except for
changes the user already had). If a file was left mutated, run the script again: the first thing it does is restore
the backup of an interrupted run. Don't run `gradlew clean` before that, because it deletes the backup. If the file
was edited after the interruption, the script doesn't touch it and says where the original is; show the user both
versions instead of deciding for them.

## 7. Analyse the survivors

This is the part that matters. For each survivor decide, with a concrete example, whether it is:

- **Equivalent**: no input tells the original code from the mutated one. Explain why in one line (e.g. "with an empty
  list the loop never starts, so the guard changes nothing"). Sometimes it reveals redundant code: say so.
- **A real gap**: there is an input for which the original and the mutant give different results, and no test uses it.
  Write that input and the expected result: it is the missing test.

Check every "real gap" by hand against the code: work out what the original and the mutant return for your input. A
proposed case that doesn't actually tell them apart is useless.

If the original's result for that input looks wrong, you have found a bug, not only a missing test. Report it
separately: a test that expects the current result would lock the bug in.

## 8. Report

Use this structure, written in the user's language:

```markdown
## Mutation testing: <File>

Tests: <TestClass> · <N> mutants · <m> killed · <s> survive (<r> real gaps, <e> equivalent) · <x> don't compile / don't apply
Score: <m>/<m + r> (<percentage> %). Equivalent mutants and those that don't compile or don't apply don't count.

### Real gaps
| Mutant | Line | Change | Bug that slips through | Missing test (input → expected) |

### Equivalent
- M3 (line 19, `n <= 0` → `n < 0`): <why it changes nothing>.

### Not covered
- Lines no test runs, if any.

### Killed
One-line summary per family (e.g. "the 4 limit mutants died in `<test name>`").
```

If any survivors are `sin confirmar`, say so next to the score, with the reason.

End by asking whether the user wants you to add the missing tests. If they say yes, write them in the existing test
class, with the style, language and libraries the project already uses. Use the area's model (section 2): if a subagent
did the analysis, continue it with SendMessage, since it already has the context. Then re-run only those mutants with
`-Ids` to confirm they now die. Don't commit unless asked.
