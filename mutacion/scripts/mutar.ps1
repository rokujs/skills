# Mutation testing: aplica cada mutante de un archivo JSON, corre las pruebas y restaura el código.
# Uso, desde la carpeta del proyecto (la skill puede estar instalada en cualquier sitio):
#   & "<carpeta de la skill>\scripts\mutar.ps1" [-Mutantes <ruta.json>] [-Ids M1,M4] [-SinConfirmar] [-TiempoMinimo 120]
#   -Mutantes      JSON con { "modulo": "app", "tarea": "test", "pruebas": [...],
#                  "mutantes": [ {id, archivo, linea, buscar, reemplazo, descripcion} ] }
#                  (por defecto build\mutacion\mutantes.json; `modulo` y `tarea` son opcionales).
#   -Ids           solo corre esos mutantes (para repetir los sobrevivientes después de agregar pruebas).
#   -SinConfirmar  no vuelve a correr los sobrevivientes con todas las pruebas del módulo.
#   -TiempoMinimo  segundos mínimos antes de dar por colgada una corrida (el límite real es
#                  el mayor entre esto y 3 veces lo que tardó la corrida base).
# Resultado: tabla en consola y build\mutacion\resultado.json (resultado-ids.json con -Ids, para no pisar
# el completo). Se guarda después de cada mutante. Salidas de Gradle en build\mutacion\salidas\.
param(
    [string]$Mutantes,
    [string[]]$Ids,
    [switch]$SinConfirmar,
    [int]$TiempoMinimo = 120
)
$ErrorActionPreference = 'Stop'

# La raíz del proyecto es la primera carpeta con gradlew.bat, subiendo desde la carpeta actual.
$raiz = (Get-Location).ProviderPath
while ($raiz -and -not (Test-Path (Join-Path $raiz 'gradlew.bat'))) { $raiz = Split-Path -Parent $raiz }
if (-not $raiz) { throw 'No se encontró gradlew.bat: corre el script desde la carpeta de un proyecto Gradle.' }

# Gradle necesita un JDK; si no hay ninguno configurado, se usa el que trae Android Studio.
if (-not $env:JAVA_HOME -and -not (Get-Command java -ErrorAction SilentlyContinue)) {
    $jdkStudio = Join-Path $env:ProgramFiles 'Android\Android Studio\jbr'
    if (-not (Test-Path $jdkStudio)) { throw 'No se encontró un JDK. Define JAVA_HOME.' }
    $env:JAVA_HOME = $jdkStudio
}

$dirTrabajo = Join-Path $raiz 'build\mutacion'
$dirSalidas = Join-Path $dirTrabajo 'salidas'
$respaldo = Join-Path $dirTrabajo 'respaldo.bin'
$respaldoMutado = Join-Path $dirTrabajo 'respaldo-mutado.bin'
$respaldoRuta = Join-Path $dirTrabajo 'respaldo-ruta.txt'
$utf8 = New-Object System.Text.UTF8Encoding $false
$utf8Estricto = New-Object System.Text.UTF8Encoding $false, $true
New-Item -ItemType Directory -Force $dirSalidas | Out-Null

function Test-MismosBytes([byte[]]$a, [byte[]]$b) {
    if ($null -eq $a -or $null -eq $b) { return $false }
    return [Convert]::ToBase64String($a) -ceq [Convert]::ToBase64String($b)
}

function Remove-Respaldo { Remove-Item $respaldoRuta, $respaldo, $respaldoMutado -Force -ErrorAction SilentlyContinue }

# Si una corrida anterior se cortó a la mitad, el archivo mutado quedó en disco: se restaura antes de nada.
# Solo si sigue tal como lo dejó el mutante; si alguien lo editó después, pisarlo borraría su trabajo.
function Restore-Respaldo {
    if (-not (Test-Path $respaldoRuta)) { return }
    $ruta = [IO.File]::ReadAllText($respaldoRuta, $utf8).Trim()
    $original = [IO.File]::ReadAllBytes($respaldo)
    $actual = if (Test-Path -LiteralPath $ruta) { [IO.File]::ReadAllBytes($ruta) } else { $null }
    if (-not (Test-MismosBytes $actual $original)) {
        $mutado = if (Test-Path $respaldoMutado) { [IO.File]::ReadAllBytes($respaldoMutado) } else { $null }
        if (-not (Test-MismosBytes $actual $mutado)) {
            throw ("Una corrida interrumpida dejó un mutante en $ruta, pero el archivo cambió después y no se toca. " +
                "El original está en $respaldo y el mutado en $respaldoMutado. Compáralos, deja bien el archivo y borra $respaldoRuta.")
        }
        [IO.File]::WriteAllBytes($ruta, $original)
        Write-Warning "Se restauró $ruta, que quedó mutado por una corrida interrumpida."
    }
    Remove-Respaldo
}

# Corre la tarea de pruebas (con filtros --tests si los hay) con límite de tiempo; la salida va a un archivo.
function Invoke-Pruebas([string[]]$filtros, [int]$segundos, [string]$archivoSalida, [string[]]$extra) {
    $argumentos = @($tareaCompleta)
    foreach ($f in $filtros) { $argumentos += '--tests', ('"' + $f + '"') }
    $argumentos += $extra
    $argumentos += '--console=plain'
    $gradlew = Join-Path $raiz 'gradlew.bat'
    $linea = '""' + $gradlew + '" ' + ($argumentos -join ' ') + ' > "' + $archivoSalida + '" 2>&1"'
    $psi = New-Object System.Diagnostics.ProcessStartInfo 'cmd.exe', ('/d /s /c ' + $linea)
    $psi.WorkingDirectory = $raiz
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    # Sin los XML de corridas anteriores, los que haya al terminar son de esta (evita culpar a un test viejo).
    if (Test-Path $dirResultadosPruebas) {
        Get-ChildItem $dirResultadosPruebas -Filter 'TEST-*.xml' | Remove-Item -Force
    }
    $inicio = Get-Date
    $proceso = [System.Diagnostics.Process]::Start($psi)
    if (-not $proceso.WaitForExit($segundos * 1000)) {
        # El worker de pruebas vive en el daemon: matar solo el cliente no basta, hay que detener el daemon.
        & cmd.exe /d /c "taskkill /T /F /PID $($proceso.Id) >nul 2>&1"
        & cmd.exe /d /c "`"$gradlew`" --stop >nul 2>&1"
        return [pscustomobject]@{ Codigo = $null; Colgado = $true; Segundos = $segundos }
    }
    return [pscustomobject]@{
        Codigo = $proceso.ExitCode; Colgado = $false; Segundos = [int]((Get-Date) - $inicio).TotalSeconds
    }
}

# Pruebas que fallaron en la última corrida (Invoke-Pruebas borra los XML de JUnit antes de empezar).
function Get-PruebasFallidas {
    if (-not (Test-Path $dirResultadosPruebas)) { return @() }
    $fallidas = @()
    foreach ($xml in Get-ChildItem $dirResultadosPruebas -Filter 'TEST-*.xml') {
        try { $doc = [xml][IO.File]::ReadAllText($xml.FullName, $utf8) }
        catch { Write-Warning "No se pudo leer $($xml.Name); se usa la salida de Gradle."; continue }
        foreach ($caso in $doc.SelectNodes('/testsuite/testcase[failure or error]')) {
            $fallidas += ($caso.GetAttribute('classname').Split('.')[-1] + '.' + $caso.GetAttribute('name'))
        }
    }
    return $fallidas
}

# Clasifica una corrida terminada: sobrevive, muerto, no compila o error.
function Get-Estado($corrida, [string]$archivoSalida) {
    if ($corrida.Colgado) { return [pscustomobject]@{ Estado = 'muerto (colgado)'; Fallidas = @() } }
    # Las pruebas fallidas van antes que el código de salida: con `ignoreFailures`, Gradle termina en 0 aunque fallen.
    $fallidas = @(Get-PruebasFallidas)
    if ($fallidas.Count -gt 0) { return [pscustomobject]@{ Estado = 'muerto'; Fallidas = $fallidas } }
    if ($corrida.Codigo -eq 0) { return [pscustomobject]@{ Estado = 'sobrevive'; Fallidas = @() } }
    $salida = [IO.File]::ReadAllText($archivoSalida)
    if ($salida -match 'compile\w*(Kotlin|Java|JavaWithJavac) FAILED' -or $salida -match 'Compilation error') {
        return [pscustomobject]@{ Estado = 'no compila'; Fallidas = @() }
    }
    # Sin XML legibles (p. ej., el módulo cambia su carpeta de build), la salida de Gradle también lo dice.
    if ($salida -match 'There were failing tests') {
        $fallidas = @([regex]::Matches($salida, '(?m)^(\S.* > .+?) FAILED\s*$') | ForEach-Object { $_.Groups[1].Value })
        return [pscustomobject]@{ Estado = 'muerto'; Fallidas = $fallidas }
    }
    return [pscustomobject]@{ Estado = 'error'; Fallidas = @() }
}

# Reemplaza `buscar` por `reemplazo` una sola vez. Con `linea`, la coincidencia debe empezar en esa línea;
# sin ella, `buscar` debe aparecer una sola vez en todo el archivo. Devuelve el texto nuevo o $null.
function Get-TextoMutado([string]$texto, $mutante) {
    $buscar = [string]$mutante.buscar
    if (-not $buscar -or $buscar -ceq [string]$mutante.reemplazo) { return $null }
    $desde = 0; $hasta = $texto.Length
    if ($mutante.linea) {
        $lineas = [regex]::Split($texto, '(?<=\n)')
        $n = [int]$mutante.linea
        if ($n -lt 1 -or $n -gt $lineas.Count) { return $null }
        for ($i = 0; $i -lt $n - 1; $i++) { $desde += $lineas[$i].Length }
        $hasta = $desde + $lineas[$n - 1].Length
    }
    $posiciones = @()
    $p = $texto.IndexOf($buscar, [StringComparison]::Ordinal)
    while ($p -ge 0) {
        if ($p -ge $desde -and $p -lt $hasta) { $posiciones += $p }
        $p = $texto.IndexOf($buscar, $p + 1, [StringComparison]::Ordinal)
    }
    if ($posiciones.Count -ne 1) { return $null }
    $p = $posiciones[0]
    return $texto.Substring(0, $p) + [string]$mutante.reemplazo + $texto.Substring($p + $buscar.Length)
}

function Get-Filtros($mutante) {
    if ($mutante.PSObject.Properties['pruebas'] -and $mutante.pruebas) { return @($mutante.pruebas) }
    return @($plan.pruebas)
}

# Un mutante completo: respaldo en disco, mutación, pruebas y restauración (siempre, en finally).
function Invoke-Mutante($mutante, [string[]]$filtros, [int]$segundos, [string]$archivoSalida) {
    $noAplica = { param($motivo) [pscustomobject]@{ Estado = 'no aplica'; Fallidas = @(); Segundos = 0; Detalle = $motivo } }
    $ruta = Join-Path $raiz ([string]$mutante.archivo)
    if (-not (Test-Path -LiteralPath $ruta -PathType Leaf)) { return & $noAplica 'el archivo no existe' }
    $original = [IO.File]::ReadAllBytes($ruta)
    try { $texto = $utf8Estricto.GetString($original) } catch { return & $noAplica 'el archivo no está en UTF-8' }
    $mutado = Get-TextoMutado $texto $mutante
    if ($null -eq $mutado) {
        return & $noAplica '`buscar` está vacío, es igual a `reemplazo` o no aparece exactamente una vez donde se indicó'
    }
    $bytesMutados = $utf8.GetBytes($mutado)
    [IO.File]::WriteAllBytes($respaldo, $original)
    [IO.File]::WriteAllBytes($respaldoMutado, $bytesMutados)
    [IO.File]::WriteAllText($respaldoRuta, $ruta, $utf8)
    try {
        [IO.File]::WriteAllBytes($ruta, $bytesMutados)
        $corrida = Invoke-Pruebas $filtros $segundos $archivoSalida
        $estado = Get-Estado $corrida $archivoSalida
        return [pscustomobject]@{
            Estado = $estado.Estado; Fallidas = $estado.Fallidas; Segundos = $corrida.Segundos; Detalle = ''
        }
    } finally {
        [IO.File]::WriteAllBytes($ruta, $original)
        Remove-Respaldo
    }
}

# Corre las pruebas sin mutar. Va sin la caché de build: un resultado sacado de ella tardaría un segundo y
# daría un límite de tiempo tan corto que los mutantes normales parecerían colgados.
function Invoke-Base([string[]]$filtros, [string]$archivoSalida) {
    $corrida = Invoke-Pruebas $filtros 1800 $archivoSalida @('--no-build-cache')
    $estado = Get-Estado $corrida $archivoSalida
    $motivo = ''
    if ($corrida.Colgado) { $motivo = 'las pruebas no terminaron en 30 minutos' }
    elseif ($estado.Estado -ne 'sobrevive') {
        $motivo = 'las pruebas fallan sin mutar nada'
        if ($estado.Fallidas.Count) { $motivo += " ($(($estado.Fallidas | Select-Object -First 3) -join ', '))" }
        elseif ([IO.File]::ReadAllText($archivoSalida) -match 'No tests found for given includes') {
            $motivo = 'ninguna prueba coincide con los filtros de `pruebas`'
        }
    }
    return [pscustomobject]@{
        Verde = -not $motivo; Motivo = $motivo; Segundos = $corrida.Segundos
        Limite = [Math]::Max($TiempoMinimo, 3 * $corrida.Segundos + 30)
    }
}

# Un solo proceso a la vez: otra corrida creería que el mutante de esta es una corrida interrumpida.
try { $candado = [IO.File]::Open((Join-Path $dirTrabajo 'en-curso.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
catch { throw "Ya hay otra corrida en marcha en $dirTrabajo. Espera a que termine." }
try {
    Restore-Respaldo

    # Con `powershell -File`, "M1,M4" llega como un solo texto: se separa aquí.
    $Ids = @($Ids | Where-Object { $_ } | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

    if (-not $Mutantes) { $Mutantes = Join-Path $dirTrabajo 'mutantes.json' }
    if (-not (Test-Path $Mutantes)) { throw "No existe el archivo de mutantes: $Mutantes" }
    $plan = [IO.File]::ReadAllText((Resolve-Path $Mutantes).Path, $utf8) | ConvertFrom-Json
    $tarea = if ($plan.tarea) { [string]$plan.tarea } else { 'test' }
    $modulo = ([string]$plan.modulo).Trim(':')
    $tareaCompleta = if ($modulo) { ":${modulo}:$tarea" } else { ":$tarea" }
    $dirModulo = if ($modulo) { Join-Path $raiz $modulo.Replace(':', '\') } else { $raiz }
    $dirResultadosPruebas = Join-Path $dirModulo "build\test-results\$tarea"

    # El id da nombre al archivo de salida y sirve para -Ids: tiene que existir y ser único.
    $lista = @($plan.mutantes | Where-Object { $_ })
    if (@($lista | Where-Object { [string]$_.id -notmatch '^[\w.-]+$' }).Count) {
        throw 'Cada mutante necesita un `id` de letras, números, puntos o guiones (M1, M2...).'
    }
    $repetidos = @($lista | Group-Object id | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
    if ($repetidos.Count) { throw "Hay ids de mutante repetidos: $($repetidos -join ', ')" }
    if ($Ids.Count) {
        $desconocidos = @($Ids | Where-Object { @($lista.id) -notcontains $_ })
        if ($desconocidos.Count) { throw "No existen estos mutantes: $($desconocidos -join ', ')" }
        $lista = @($lista | Where-Object { $Ids -contains $_.id })
    }
    if ($lista.Count -eq 0) { throw 'No hay mutantes para correr.' }

    # 1. Corrida base: sin mutar, las pruebas tienen que pasar; si no, ningún resultado significaría nada.
    # Si algún mutante va sin filtros, usa todo el módulo, así que la base también.
    $sinFiltros = @($lista | Where-Object { -not @(Get-Filtros $_ | Where-Object { $_ }).Count }).Count -gt 0
    $filtrosBase = @()
    if (-not $sinFiltros) {
        $filtrosBase = @($lista | ForEach-Object { Get-Filtros $_ } | Where-Object { $_ } | Select-Object -Unique)
    }
    $nombreBase = if ($sinFiltros) { 'todas las pruebas del módulo' } else { $filtrosBase -join ', ' }
    Write-Host "Corrida base ($nombreBase)..." -ForegroundColor Cyan
    $salidaBase = Join-Path $dirSalidas 'base.txt'
    $base = Invoke-Base $filtrosBase $salidaBase
    if (-not $base.Verde) { throw "No se puede empezar: $($base.Motivo). Revisa $salidaBase." }
    Write-Host "Base en verde ($($base.Segundos) s). Límite por mutante: $($base.Limite) s." -ForegroundColor Green

    # 2. Un mutante a la vez. El resultado se guarda tras cada uno: una corrida cortada no pierde lo anterior.
    $resultados = @()
    $resultadoJson = Join-Path $dirTrabajo $(if ($Ids.Count) { 'resultado-ids.json' } else { 'resultado.json' })
    function Save-Resultados { [IO.File]::WriteAllText($resultadoJson, (ConvertTo-Json @($resultados) -Depth 5), $utf8) }
    foreach ($m in $lista) {
        Write-Host ("[{0}/{1}] {2} {3}:{4} — {5}" -f ($resultados.Count + 1), $lista.Count, $m.id,
            (Split-Path ([string]$m.archivo) -Leaf), $m.linea, $m.descripcion)
        $r = Invoke-Mutante $m (Get-Filtros $m) $base.Limite (Join-Path $dirSalidas "$($m.id).txt")
        $resultados += [pscustomobject][ordered]@{
            id = $m.id; archivo = $m.archivo; linea = $m.linea; descripcion = $m.descripcion
            buscar = $m.buscar; reemplazo = $m.reemplazo; estado = $r.Estado; fallidas = @($r.Fallidas)
            segundos = $r.Segundos; detalle = $r.Detalle
        }
        Save-Resultados
        $color = switch -Wildcard ($r.Estado) { 'muerto*' { 'Green' } 'sobrevive' { 'Red' } default { 'Yellow' } }
        $detalle = if ($r.Detalle) { ": $($r.Detalle)" } elseif (@($r.Fallidas).Count) { ' por ' + (($r.Fallidas | Select-Object -First 3) -join ', ') } else { '' }
        Write-Host "    $($r.Estado)$detalle ($($r.Segundos) s)" -ForegroundColor $color
    }

    # 3. Los sobrevivientes se confirman con todas las pruebas del módulo: otra clase de test podría matarlos.
    # Antes se corren todas sin mutar: si alguna ya fallaba, "mataría" a cualquier mutante sin haberlo detectado.
    $sobrevivientes = @($resultados | Where-Object { $_.estado -eq 'sobrevive' })
    if (-not $SinConfirmar -and -not $sinFiltros -and $sobrevivientes.Count -gt 0) {
        Write-Host "`nConfirmando $($sobrevivientes.Count) sobreviviente(s) con todas las pruebas..." -ForegroundColor Cyan
        $salidaTodas = Join-Path $dirSalidas 'base-todas.txt'
        $baseTodas = Invoke-Base @() $salidaTodas
        if (-not $baseTodas.Verde) {
            Write-Warning "Sobrevivientes sin confirmar: con todo el módulo, $($baseTodas.Motivo). Revisa $salidaTodas."
        }
        foreach ($fila in $sobrevivientes) {
            if (-not $baseTodas.Verde) { $fila.detalle = 'sin confirmar: ' + $baseTodas.Motivo; continue }
            $mutante = $lista | Where-Object { $_.id -eq $fila.id }
            $r = Invoke-Mutante $mutante @() $baseTodas.Limite (Join-Path $dirSalidas "$($fila.id)-todas.txt")
            $fila.detalle = 'confirmado con todas las pruebas del módulo'
            if ($r.Estado -like 'muerto*') { $fila.estado = "$($r.Estado) (suite completa)"; $fila.fallidas = @($r.Fallidas) }
            elseif ($r.Estado -ne 'sobrevive') { $fila.detalle = "sin confirmar: $($r.Estado) al correr todas las pruebas" }
            Save-Resultados
            Write-Host "    $($fila.id): $($fila.estado) ($($fila.detalle))"
        }
        Save-Resultados
    }

    # 4. Resumen. Los que no compilan o no aplican no cuentan para la puntuación.
    $validos = @($resultados | Where-Object { $_.estado -like 'muerto*' -or $_.estado -eq 'sobrevive' })
    $muertos = @($validos | Where-Object { $_.estado -like 'muerto*' })
    Write-Host ''
    $resultados | Format-Table id, linea, estado, descripcion -AutoSize | Out-String -Width 200 | Write-Host
    if ($validos.Count -gt 0) {
        Write-Host ("Muertos: {0}/{1} ({2:N0} %). Sobreviven: {3}. Otros: {4}." -f $muertos.Count, $validos.Count,
            (100.0 * $muertos.Count / $validos.Count), ($validos.Count - $muertos.Count),
            ($resultados.Count - $validos.Count)) -ForegroundColor Cyan
    }
    Write-Host "Resultado: $resultadoJson" -ForegroundColor Cyan
} finally {
    $candado.Dispose()
}
