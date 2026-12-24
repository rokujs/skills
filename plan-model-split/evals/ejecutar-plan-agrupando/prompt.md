---
tags: [skill-creator]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

Usa la skill plan-model-split. Para este ejercicio, da por hecho que el modelo de la sesión es Sonnet con esfuerzo medium, aunque tu entorno indique otro. Este plan ya está aprobado, ejecútalo (pero de momento NO lances subagentes ni edites código: escribe en ejecucion.md exactamente qué harías en cada paso, qué llamadas a Agent harías con qué parámetros y el brief completo de cada una).

Reparto: 1 Haiku·low, 2 Haiku·medium, 3 Sonnet·high, 4 Opus·high, 5 Haiku·low
1. Renombrar la función getData a fetchReport en src/api/reports.ts y en los 14 archivos que la importan — Modelo: Haiku · Esfuerzo: low
2. Documentar en docs/api.md todos los endpoints de src/api/, con un ejemplo de petición y respuesta para cada uno — Modelo: Haiku · Esfuerzo: medium
3. Añadir a src/ui/ReportTable.tsx filtros por fecha y estado, cubriendo rangos vacíos, fechas inválidas y zonas horarias — Modelo: Sonnet · Esfuerzo: high
4. Corregir la condición de carrera entre la invalidación del caché y las escrituras concurrentes en src/cache/store.ts — Modelo: Opus · Esfuerzo: high
5. Cambiar la cadena "1.4.0" por "1.5.0" en src/version.ts — Modelo: Haiku · Esfuerzo: low
6. Ejecutar npm test y revisar los diffs — Modelo: sesión

El proyecto escribe comentarios y commits en español.
