# skills

Mis skills para Claude Code. Cada carpeta es una skill (`<nombre>/SKILL.md`).

| Skill | Qué hace |
|---|---|
| [mutacion](mutacion/SKILL.md) | Mutation testing para proyectos Kotlin o Java con Gradle (en Windows): mete errores pequeños en la lógica pura, corre las pruebas JVM con cada uno y reporta qué comportamiento no verifica ningún test. |
| [plan-model-split](plan-model-split/SKILL.md) | Asigna modelo (Haiku, Sonnet, Opus) y esfuerzo (low, medium, high) a cada paso de un plan de implementación y, al implementarlo, delega en subagentes los pasos cuyo modelo es distinto al de la sesión; el resto los hace la propia sesión. |
| [revisar-skill](revisar-skill/SKILL.md) | Escanea una skill con SkillSpector y la revisa a mano antes de instalarla, muestra los hallazgos y espera tu aprobación. |

## Instalación en otro equipo

Clona el repo como carpeta de skills de usuario (si ya existe `~/.claude/skills`, muévela antes):

```powershell
git clone https://github.com/rokujs/skills.git "$env:USERPROFILE\.claude\skills"
```

Para actualizar:

```powershell
git -C "$env:USERPROFILE\.claude\skills" pull
```

Claude Code carga las skills al iniciar la sesión. La carpeta `evals/`, en las skills que la tienen, contiene casos de prueba y no hace falta para usarlas.
