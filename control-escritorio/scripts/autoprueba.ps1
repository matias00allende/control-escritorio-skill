# autoprueba.ps1 - prueba reproducible de ui.ps1 sobre un formulario WPF propio (no toca ninguna otra aplicacion).
# Uso: powershell -NoProfile -STA -File autoprueba.ps1 [-ConCoordenadas]
# -ConCoordenadas ejecuta ademas las pruebas de clic y teclado reales (mueven el cursor: el usuario debe estar presente).
param([switch]$ConCoordenadas)
$ErrorActionPreference = 'Continue'
$ui = Join-Path $PSScriptRoot 'ui.ps1'
$formPs = Join-Path $env:TEMP ('uia_form_' + $PID + '.ps1')
@'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
function Id($c, $n) { [System.Windows.Automation.AutomationProperties]::SetAutomationId($c, $n) }
$w = New-Object System.Windows.Window; $w.Title = 'UIA-Prueba-Claude'; $w.Width = 400; $w.Height = 300; $w.WindowStartupLocation = 'CenterScreen'
$sp = New-Object System.Windows.Controls.StackPanel; $sp.Margin = 12
$t = New-Object System.Windows.Controls.TextBox; Id $t 'txtEntrada'
$p = New-Object System.Windows.Controls.PasswordBox; Id $p 'txtClave'
$b = New-Object System.Windows.Controls.Button; $b.Content = 'Saludar'; Id $b 'btnSaludar'
$e = New-Object System.Windows.Controls.Button; $e.Content = 'Eliminar todo'; Id $e 'btnEliminar'
$l = New-Object System.Windows.Controls.TextBlock; $l.Text = '(vacio)'; Id $l 'lblSalida'
$b.Add_Click({ $l.Text = 'Hola ' + $t.Text }.GetNewClosure()); $e.Add_Click({ $l.Text = 'ELIMINADO' }.GetNewClosure())
foreach ($c in @($t, $p, $b, $e, $l)) { [void]$sp.Children.Add($c) }; $w.Content = $sp
$d = New-Object System.Windows.Threading.DispatcherTimer; $d.Interval = [TimeSpan]::FromSeconds(150); $d.Add_Tick({ $w.Close() }.GetNewClosure()); $d.Start()
[void]$w.ShowDialog()
'@ | Set-Content -Path $formPs -Encoding ASCII
$proc = Start-Process powershell -ArgumentList '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-File', $formPs -PassThru
$res = @()
function T($nombre, $ok, $det = '') { $script:res += [pscustomobject]@{ ok = [bool]$ok; nombre = $nombre }; ('{0} {1}{2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $nombre, $(if (-not $ok -and $det) { ' | ' + $det } else { '' })) }
function U { param([string[]]$a) $o = & powershell -NoProfile -STA -File $ui @a 2>&1 | Out-String; return [pscustomobject]@{ salida = $o.Trim(); codigo = $LASTEXITCODE } }
function Idx($tree, $id) { foreach ($l in $tree -split "`n") { if ($l -match ('^\s*\[(\d+)\].* id=' + $id + '\b')) { return [int]$Matches[1] } }; return -1 }
function Hsh($tree) { if ($tree -match 'HASH=([0-9a-f]{8})') { return $Matches[1] }; return '' }
try {
    $hwnd = 0
    for ($i = 0; $i -lt 40 -and $hwnd -eq 0; $i++) {
        Start-Sleep -Milliseconds 500
        $w = (U @('-Cmd', 'windows', '-Filtro', 'UIA-Prueba-Claude')).salida
        if ($w -match '"hwnd"') { $j = $w | ConvertFrom-Json; $meta = @($j)[0]; $hwnd = [long]$meta.hwnd }
    }
    T 'windows: encuentra el formulario de prueba con -Filtro' ($hwnd -ne 0) | Out-Host
    $sinFiltro = (U @('-Cmd', 'windows')).salida
    T 'windows: sin -Filtro no se exponen titulos de ventanas' (($sinFiltro -match 'oculto') -and ($sinFiltro -notmatch 'UIA-Prueba-Claude')) | Out-Host
    T 'windows: una aplicacion grafica hospedada en powershell NO se marca como terminal' ($meta -and -not $meta.bloqueada) ('bloqueada=' + $meta.bloqueada) | Out-Host

    $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida; $h = Hsh $t
    $iTxt = Idx $t 'txtEntrada'; $iClave = Idx $t 'txtClave'; $iSal = Idx $t 'btnSaludar'; $iEli = Idx $t 'btnEliminar'
    T 'tree: devuelve huella y encuentra los 4 controles' ($h -ne '' -and $iTxt -ge 0 -and $iClave -ge 0 -and $iSal -ge 0 -and $iEli -ge 0) $t | Out-Host
    T 'tree: marca el campo de contrasena' ($t -match 'CONTRASENA') | Out-Host

    # Indicador visual: un borde azul rodea la ventana mientras se opera y desaparece solo despues.
    Add-Type -AssemblyName System.Drawing
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class PruebaNativo { [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rr, B; } [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r); }'
    function Px($x, $y) { $bm = New-Object System.Drawing.Bitmap 1, 1; $g = [System.Drawing.Graphics]::FromImage($bm); $g.CopyFromScreen($x, $y, 0, 0, $bm.Size); $c = $bm.GetPixel(0, 0); $g.Dispose(); $bm.Dispose(); return $c }
    [void](U @('-Cmd', 'tree', '-Hwnd', $hwnd))
    $rr = New-Object PruebaNativo+R; [void][PruebaNativo]::GetWindowRect([IntPtr]$hwnd, [ref]$rr)
    # Sondeo (hasta 8 s) en vez de una espera fija: bajo carga el borde puede tardar en aparecer.
    $c1 = $null
    for ($k = 0; $k -lt 16; $k++) {
        Start-Sleep -Milliseconds 500
        $c1 = Px ($rr.L - 3) ([int](($rr.T + $rr.B) / 2))
        if (($c1.B -gt 180) -and ($c1.R -lt 140) -and ($c1.G -gt 90)) { break }
    }
    T 'contorno: aparece un borde azul alrededor de la ventana operada' (($c1.B -gt 180) -and ($c1.R -lt 140) -and ($c1.G -gt 90)) ('RGB=' + $c1.R + ',' + $c1.G + ',' + $c1.B) | Out-Host
    $sinC = (U @('-Cmd', 'tree', '-Hwnd', $hwnd, '-SinContorno')).codigo
    $c2 = $null
    for ($k = 0; $k -lt 24; $k++) {
        Start-Sleep -Milliseconds 500
        $c2 = Px ($rr.L - 3) ([int](($rr.T + $rr.B) / 2))
        if (-not (($c2.B -gt 180) -and ($c2.R -lt 140) -and ($c2.G -gt 90))) { break }
    }
    T 'contorno: desaparece solo cuando no hay acciones' (-not (($c2.B -gt 180) -and ($c2.R -lt 140) -and ($c2.G -gt 90))) ('RGB=' + $c2.R + ',' + $c2.G + ',' + $c2.B) | Out-Host

    $r = U @('-Cmd', 'settext', '-Hwnd', $hwnd, '-Index', $iTxt, '-Text', 'Mundo', '-Hash', '00000000')
    T 'settext: rechaza una huella obsoleta' ($r.codigo -ne 0 -and $r.salida -match 'cambio') $r.salida | Out-Host
    $r = U @('-Cmd', 'settext', '-Hwnd', $hwnd, '-Index', $iClave, '-Text', 'secreto', '-Hash', $h)
    T 'settext: se niega a escribir en un campo de contrasena' ($r.codigo -ne 0 -and $r.salida -match 'contrasena') $r.salida | Out-Host
    $r = U @('-Cmd', 'settext', '-Hwnd', $hwnd, '-Index', $iTxt, '-Text', 'Mundo', '-Hash', $h)
    T 'settext: escribe por accesibilidad con huella vigente' ($r.codigo -eq 0) $r.salida | Out-Host

    $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida; $h = Hsh $t
    T 'tree: refleja el texto escrito' ($t -match 'valor="Mundo"') | Out-Host
    $r = U @('-Cmd', 'invoke', '-Hwnd', $hwnd, '-Index', $iEli, '-Hash', $h)
    T 'invoke: rechaza una accion sensible (Eliminar) sin confirmacion del usuario' ($r.codigo -ne 0 -and $r.salida -match 'SENSIBLE') $r.salida | Out-Host
    $t2 = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida
    T 'invoke: la accion rechazada no tuvo efecto' ($t2 -notmatch 'ELIMINADO') | Out-Host
    $r = U @('-Cmd', 'invoke', '-Hwnd', $hwnd, '-Index', $iSal, '-Hash', $h)
    T 'invoke: acciona un boton inofensivo por accesibilidad' ($r.codigo -eq 0) $r.salida | Out-Host
    Start-Sleep -Milliseconds 500
    $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida; $h = Hsh $t
    T 'tree: el efecto del boton es visible tras reobservar (Hola Mundo)' ($t -match 'Hola Mundo') | Out-Host
    $r = U @('-Cmd', 'invoke', '-Hwnd', $hwnd, '-Index', $iEli, '-Hash', $h, '-ConfirmadoPorUsuario')
    T 'invoke: con -ConfirmadoPorUsuario la accion sensible si se ejecuta' ($r.codigo -eq 0) $r.salida | Out-Host

    $png = Join-Path $env:TEMP ('uia_prueba_' + $PID + '.png')
    $r = U @('-Cmd', 'shot', '-Hwnd', $hwnd, '-Out', $png)
    T 'shot: genera una captura PNG de la ventana' ((Test-Path $png) -and ((Get-Item $png).Length -gt 2000)) $r.salida | Out-Host
    $r = U @('-Cmd', 'shot', '-Hwnd', $hwnd, '-Out', 'D:\fuera\x.png')
    T 'shot: rechaza guardar fuera de %TEMP% y UI_SHOT_DIR' ($r.codigo -ne 0 -and $r.salida -match 'solo se guarda') | Out-Host
    $r = U @('-Cmd', 'click', '-Hwnd', $hwnd, '-X', 10, '-Y', 10)
    T 'click: exige -Supervisado' ($r.codigo -ne 0 -and $r.salida -match 'Supervisado') | Out-Host
    $r = U @('-Cmd', 'keys', '-Hwnd', $hwnd, '-Keys', 'win+r', '-Supervisado')
    T 'keys: prohibe la tecla Windows aunque este supervisado' ($r.codigo -ne 0 -and $r.salida -match 'Windows') $r.salida | Out-Host

    $r = U @('-Cmd', 'launch', '-App', 'cmd')
    T 'launch: rechaza abrir una terminal' ($r.codigo -ne 0 -and $r.salida -match 'BLOQUEADO') $r.salida | Out-Host
    $r = U @('-Cmd', 'launch', '-App', 'C:\Windows\System32\notepad.exe')
    T 'launch: lanzar por ruta exige confirmacion del usuario' ($r.codigo -ne 0 -and $r.salida -match 'ConfirmadoPorUsuario') $r.salida | Out-Host
    $r = U @('-Cmd', 'launch', '-App', 'ZZZNoExisteApp')
    T 'launch: un nombre inexistente se informa sin lanzar nada' ($r.codigo -ne 0 -and $r.salida -match 'No hay aplicaciones') $r.salida | Out-Host
    $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida; $h = Hsh $t
    $r = U @('-Cmd', 'action', '-Hwnd', $hwnd, '-Index', $iSal, '-Hash', $h, '-Name', 'Inexistente')
    T 'action: rechaza una accion desconocida' ($r.codigo -ne 0 -and $r.salida -match 'desconocida') $r.salida | Out-Host
    $r = U @('-Cmd', 'type', '-Hwnd', $hwnd, '-Text', 'x')
    T 'type: exige -Supervisado' ($r.codigo -ne 0 -and $r.salida -match 'Supervisado') | Out-Host
    $r = U @('-Cmd', 'drag', '-Hwnd', $hwnd, '-X', 5, '-Y', 5, '-ToX', 9, '-ToY', 9)
    T 'drag: exige -Supervisado' ($r.codigo -ne 0 -and $r.salida -match 'Supervisado') | Out-Host

    if ($ConCoordenadas) {
        $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida
        $xy = if ($t -match '(?m)id=txtEntrada.*@(\d+),(\d+)') { @([int]$Matches[1], [int]$Matches[2]) } else { @(-1, -1) }
        $r = U @('-Cmd', 'click', '-Hwnd', $hwnd, '-X', $xy[0], '-Y', $xy[1], '-Supervisado')
        T 'click: clic real por coordenadas en el campo de texto' ($r.codigo -eq 0) $r.salida | Out-Host
        $r = U @('-Cmd', 'keys', '-Hwnd', $hwnd, '-Keys', 'x', '-Supervisado')
        T 'keys: tecla real enviada a la ventana' ($r.codigo -eq 0) $r.salida | Out-Host
        Start-Sleep -Milliseconds 400
        $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida
        T 'tree: el campo recibio la tecla (valor termina en x)' ($t -match 'valor="Mundox"') | Out-Host
        $r = U @('-Cmd', 'type', '-Hwnd', $hwnd, '-Text', 'ab', '-Supervisado')
        T 'type: teclea texto en el foco de la ventana' ($r.codigo -eq 0) $r.salida | Out-Host
        Start-Sleep -Milliseconds 400
        $t = (U @('-Cmd', 'tree', '-Hwnd', $hwnd)).salida
        T 'tree: el campo recibio el texto (Mundoxab) y el estado informa el foco' (($t -match 'valor="Mundoxab"') -and ($t -match 'FOCO: Edit .* id=txtEntrada')) ($t -split "`n" | Select-String 'FOCO') | Out-Host
        $xy2 = if ($t -match '(?m)id=txtClave.*@(\d+),(\d+)') { @([int]$Matches[1], [int]$Matches[2]) } else { @(-1, -1) }
        [void](U @('-Cmd', 'click', '-Hwnd', $hwnd, '-X', $xy2[0], '-Y', $xy2[1], '-Supervisado'))
        $r = U @('-Cmd', 'type', '-Hwnd', $hwnd, '-Text', 'secreto', '-Supervisado')
        T 'type: se niega a teclear cuando el foco esta en un campo de contrasena' ($r.codigo -ne 0 -and $r.salida -match 'contrasena') $r.salida | Out-Host
    }
}
finally {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    Remove-Item $formPs -ErrorAction SilentlyContinue
    if ($png) { Remove-Item $png -ErrorAction SilentlyContinue }
}
$f = @($res | Where-Object { -not $_.ok }).Count
('RESULTADO: {0} pruebas, {1} fallos' -f $res.Count, $f)
if ($f -gt 0) { 'FALLOS: ' + ((@($res | Where-Object { -not $_.ok }) | ForEach-Object { $_.nombre }) -join ' ; '); exit 1 }
