# ui.ps1 - control de aplicaciones de escritorio Windows con UI Automation (sin dependencias nuevas).
# Windows PowerShell 5.1. Uso: powershell -NoProfile -STA -File ui.ps1 -Cmd <orden> [parametros]
# Superficie equivalente a la del plugin computer-use de Codex (todo se hace sobre UNA ventana):
#   windows (listar) | launch | activate | tree (estado) | shot | invoke (clic por indice) | settext (set_value)
#   action (acciones secundarias) | scroll | click | type | keys | drag
# Principio: observar, actuar UNA vez, volver a observar. Los indices solo valen para la observacion que los
# produjo (-Hash); si el arbol cambio, la accion se rechaza. Prohibiciones y confirmaciones se aplican AQUI.
param(
    [Parameter(Mandatory = $true)][ValidateSet('windows', 'launch', 'activate', 'tree', 'shot', 'invoke', 'settext', 'action', 'scroll', 'click', 'type', 'keys', 'drag')][string]$Cmd,
    [long]$Hwnd = 0, [int]$Index = -1, [string]$Hash = '', [string]$Text = '', [string]$Out = '', [string]$App = '', [string]$Name = '',
    [int]$X = -1, [int]$Y = -1, [int]$ToX = -1, [int]$ToY = -1, [int]$ScrollX = 0, [int]$ScrollY = 0,
    [string]$Keys = '', [string]$Button = 'left', [int]$Clicks = 1, [int]$Depth = 8, [string]$Filtro = '',
    [switch]$ConfirmadoPorUsuario, [switch]$Supervisado, [switch]$SinContorno
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, UIAutomationClientsideProviders, System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class UiNative {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Explicit)] public struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] public struct INPUT { public uint type; public INPUTUNION u; }
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint f);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint f, UIntPtr e);
  [DllImport("user32.dll", SetLastError = true)] public static extern uint SendInput(uint n, INPUT[] i, int size);
  public static void TypeText(string s) {
    foreach (char c in s) {
      INPUT[] a = new INPUT[2];
      a[0].type = 1; a[0].u.ki.wScan = c; a[0].u.ki.dwFlags = 4;
      a[1].type = 1; a[1].u.ki.wScan = c; a[1].u.ki.dwFlags = 4 | 2;
      SendInput(2, a, Marshal.SizeOf(typeof(INPUT)));
      System.Threading.Thread.Sleep(8);
    }
  }
}
'@

# --- Procesos y ventanas que nunca se automatizan (terminales, gestores de contrasenas, seguridad, autenticacion)
$Bloqueados = @{
    terminal  = 'WindowsTerminal|cmd|conhost|wsl|wslhost|bash|mintty|OpenConsole|wt|wezterm-gui|alacritty'
    secretos  = 'KeePass|KeePassXC|1Password|Bitwarden|LastPass|Dashlane|NordPass|Keeper|RoboForm'
    seguridad = 'SecurityHealth|MsMpEng|SecHealthUI|Bitdefender|bdagent|bdservicehost|Defender|mbam|avast|AvastUI|ekrn|egui|CylanceUI|mmc|regedit|msconfig|taskmgr|gpedit|secpol'
    autentic  = 'consent|CredentialUIBroker|LogonUI|LockApp|winlogon|CredentialEnrollmentManager'
}
$TituloBloqueado = 'Ejecutar|^Run$|Seguridad de Windows|Windows Security|Control de cuentas|User Account Control|Credential|Credenciales|Iniciar sesi|Sign in|S.mbolo del sistema|Command Prompt|Administrador de tareas|Task Manager|Editor del Registro|Registry Editor'
function Razon-Bloqueo($proc, $titulo, $clase) {
    # powershell/pwsh solo se bloquean si la ventana es una consola; una aplicacion grafica hospedada en ellos no lo es.
    if ($proc -match '^(powershell|pwsh)$') {
        if ($clase -match 'Console|CASCADIA|PseudoConsole') { return 'terminal' }
    } else {
        foreach ($k in $Bloqueados.Keys) { if ($proc -match ('^(' + $Bloqueados[$k] + ')$')) { return $k } }
    }
    if ($titulo -match $TituloBloqueado) { return 'dialogo_sensible' }
    return $null
}
function Info-Ventana($el) {
    $h = [int64]$el.Current.NativeWindowHandle
    $p = $null; try { $p = (Get-Process -Id $el.Current.ProcessId -ErrorAction Stop).ProcessName } catch { }
    [pscustomobject]@{ hwnd = $h; pid = $el.Current.ProcessId; proceso = $p; titulo = $el.Current.Name; clase = $el.Current.ClassName; bloqueada = (Razon-Bloqueo $p $el.Current.Name $el.Current.ClassName) }
}
function Mostrar-Contorno([long]$h) {
    # Indicador visual (borde azul) de que la IA opera la ventana. Se desactiva con -SinContorno o UI_SIN_CONTORNO=1.
    if ($SinContorno -or $env:UI_SIN_CONTORNO -eq '1') { return }
    try {
        $r = New-Object UiNative+RECT; [void][UiNative]::GetWindowRect([IntPtr]$h, [ref]$r)
        $ancho = $r.R - $r.L; $alto = $r.B - $r.T
        if ($ancho -le 0 -or $alto -le 0) { return }
        $marca = Join-Path $env:TEMP ('ui_contorno_' + $h + '.txt'); $pidf = Join-Path $env:TEMP ('ui_contorno_' + $h + '.pid')
        Set-Content -Path $marca -Value ('{0},{1},{2},{3},{4}' -f [DateTime]::UtcNow.Ticks, $r.L, $r.T, $ancho, $alto) -Encoding ASCII
        $viva = $false
        if (Test-Path $pidf) { $pv = [int](Get-Content $pidf -TotalCount 1); $pr = Get-Process -Id $pv -ErrorAction SilentlyContinue; if ($pr -and $pr.ProcessName -match 'powershell') { $viva = $true } }
        if (-not $viva) {
            Start-Process powershell -ArgumentList '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-File', (Join-Path $PSScriptRoot 'contorno.ps1'), '-Hwnd', $h | Out-Null
        }
    } catch { }
}
function Exigir-Ventana([long]$h) {
    if ($h -le 0) { throw 'Falta -Hwnd (obtenerlo con -Cmd windows).' }
    $el = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$h)
    $i = Info-Ventana $el
    if ($i.bloqueada) { throw ('VENTANA BLOQUEADA (' + $i.bloqueada + '): ' + $i.proceso + ' / ' + $i.titulo + '. No se automatiza.') }
    Mostrar-Contorno $h
    return $el
}
function Activar-Ventana([long]$h) {
    # Como en Codex, las entradas activan su ventana objetivo; se comprueba que quedo al frente antes de actuar.
    if ([UiNative]::IsIconic([IntPtr]$h)) { [void][UiNative]::ShowWindow([IntPtr]$h, 9) }
    [void][UiNative]::SetForegroundWindow([IntPtr]$h); Start-Sleep -Milliseconds 250
    if ([UiNative]::GetForegroundWindow() -ne [IntPtr]$h) { throw 'La ventana no quedo en primer plano; no se envia entrada (otra ventana la cubre o el usuario esta usando el equipo).' }
}
function Foco-En-Ventana($raiz) {
    try {
        $f = [System.Windows.Automation.AutomationElement]::FocusedElement
        if ($f -ne $null -and $f.Current.ProcessId -eq $raiz.Current.ProcessId) { return $f }
    } catch { }
    return $null
}
function Recorrer($raiz, [int]$prof) {
    $lista = New-Object System.Collections.ArrayList
    $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
    function Visitar($el, $d) {
        if ($lista.Count -ge 400 -or $d -gt $prof) { return }
        [void]$lista.Add([pscustomobject]@{ el = $el; d = $d })
        $c = $walker.GetFirstChild($el)
        while ($c -ne $null) { Visitar $c ($d + 1); $c = $walker.GetNextSibling($c) }
    }
    Visitar $raiz 0
    return $lista
}
function Linea($n, $it) {
    $c = $it.el.Current; $tipo = $c.ControlType.ProgrammaticName -replace '^ControlType\.', ''
    $v = ''
    try { $vp = $it.el.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern); if (-not $c.IsPassword) { $v = $vp.Current.Value } else { $v = '***' } } catch { }
    $est = ''; if (-not $c.IsEnabled) { $est += ' [deshabilitado]' }; if ($c.IsPassword) { $est += ' [CONTRASENA]' }
    $xy = ''
    try {
        $b = $c.BoundingRectangle
        if (-not [double]::IsInfinity($b.X) -and $b.Width -gt 0) { $xy = ' @{0},{1}' -f [int]($b.X + $b.Width / 2 - $script:OX), [int]($b.Y + $b.Height / 2 - $script:OY) }
    } catch { }
    return ('{0}[{1}] {2} "{3}" id={4} valor="{5}"{6}{7}' -f ('  ' * $it.d), $n, $tipo, $c.Name, $c.AutomationId, $v, $est, $xy)
}
function Huella($lineas) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($lineas -join "`n")))) -replace '-', '').Substring(0, 8).ToLower()
}
function Observar($h) {
    $raiz = Exigir-Ventana $h
    $rr = New-Object UiNative+RECT; [void][UiNative]::GetWindowRect([IntPtr]$h, [ref]$rr)
    $script:OX = $rr.L; $script:OY = $rr.T
    $lista = Recorrer $raiz $Depth
    $lineas = @(); for ($n = 0; $n -lt $lista.Count; $n++) { $lineas += (Linea $n $lista[$n]) }
    return [pscustomobject]@{ lista = $lista; lineas = $lineas; hash = (Huella $lineas); raiz = $raiz }
}
function Elemento-Observado($h) {
    $o = Observar $h
    if ($Hash -eq '' -or $Hash -ne $o.hash) { throw ('El arbol cambio o falta -Hash (actual: ' + $o.hash + '). Reobservar con -Cmd tree antes de actuar.') }
    if ($Index -lt 0 -or $Index -ge $o.lista.Count) { throw 'Indice fuera de rango.' }
    return $o.lista[$Index].el
}
$Sensibles = 'eliminar|borrar|suprimir|delete|remove|quitar|enviar|send|publicar|post|pagar|pay|comprar|buy|instalar|install|permitir|allow|aceptar|confirmar|desinstalar|formatear|vaciar|empty|firmar|sign|cambiar contrase|reset'
function Exigir-Confirmacion($el) {
    $n = $el.Current.Name + ' ' + $el.Current.AutomationId
    if ($n -match $Sensibles -and -not $ConfirmadoPorUsuario) {
        throw ('ACCION SENSIBLE (' + $el.Current.Name + '): preguntar al usuario en este momento y repetir con -ConfirmadoPorUsuario.')
    }
}
function Exigir-Supervisado([string]$que) { if (-not $Supervisado) { throw ($que + ' exige -Supervisado (el usuario esta presente y de acuerdo).') } }
function Exigir-Foco-Seguro($raiz) {
    $f = Foco-En-Ventana $raiz
    if ($f -ne $null -and $f.Current.IsPassword) { throw 'El foco esta en un campo de contrasena: nunca se escribe en ellos.' }
}
function Punto-Ventana([long]$h, [int]$px, [int]$py) {
    $r = New-Object UiNative+RECT; [void][UiNative]::GetWindowRect([IntPtr]$h, [ref]$r)
    if ($px -lt 0 -or $py -lt 0 -or $px -ge ($r.R - $r.L) -or $py -ge ($r.B - $r.T)) { throw 'Coordenadas fuera de la ventana (son relativas a su esquina superior izquierda).' }
    return [pscustomobject]@{ x = $r.L + $px; y = $r.T + $py }
}
function Boton-Flags([string]$b) {
    switch ($b.ToLower()) { { $_ -in 'right', 'r' } { return @(0x08, 0x10) } { $_ -in 'middle', 'm' } { return @(0x20, 0x40) } default { return @(0x02, 0x04) } }
}
$VK = @{ enter = 0x0D; return = 0x0D; tab = 0x09; esc = 0x1B; escape = 0x1B; space = 0x20; backspace = 0x08; delete = 0x2E; up = 0x26; down = 0x28; left = 0x25; right = 0x27; home = 0x24; end = 0x23; pageup = 0x21; pagedown = 0x22
    ctrl = 0x11; control = 0x11; control_l = 0x11; control_r = 0x11; shift = 0x10; shift_l = 0x10; shift_r = 0x10; alt = 0x12; alt_l = 0x12; alt_r = 0x12
    period = 0xBE; comma = 0xBC; minus = 0xBD; plus = 0xBB; slash = 0xBF; semicolon = 0xBA; kp_add = 0x6B; kp_subtract = 0x6D; kp_multiply = 0x6A; kp_divide = 0x6F; kp_decimal = 0x6E; kp_enter = 0x0D }
foreach ($n in 97..122) { $VK[[string][char]$n] = $n - 32 }
foreach ($d in 0..9) { $VK[[string]$d] = 0x30 + $d; $VK['kp_' + $d] = 0x60 + $d }
foreach ($f in 1..12) { $VK['f' + $f] = 0x6F + $f }

switch ($Cmd) {
    'windows' {
        # Privacidad: sin -Filtro solo se listan procesos (sin titulos); los titulos se muestran unicamente
        # para las ventanas cuyo proceso o titulo coincide con el -Filtro que nombra la aplicacion objetivo.
        $raiz = [System.Windows.Automation.AutomationElement]::RootElement
        $hijos = $raiz.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
        $res = foreach ($w in $hijos) {
            if ($w.Current.NativeWindowHandle -eq 0 -or $w.Current.Name -eq '' -or $w.Current.IsOffscreen) { continue }
            $i = Info-Ventana $w
            if ($Filtro -eq '') { $i.titulo = '(oculto: usar -Filtro con el nombre de la aplicacion)'; $i }
            elseif ($i.titulo -match $Filtro -or $i.proceso -match $Filtro) { $i }
        }
        @($res) | ConvertTo-Json -Depth 3
    }
    'launch' {
        if ($App -eq '') { throw 'Falta -App (nombre del menu Inicio, o ruta a un .exe).' }
        $base = [IO.Path]::GetFileNameWithoutExtension($App)
        $razon = Razon-Bloqueo $base $App ''
        if ($razon -or $App -match '(?i)\b(cmd|powershell|pwsh|terminal|ejecutar|regedit|keepass|1password|bitwarden|lastpass|defender|seguridad de windows)\b') { throw ('LANZAMIENTO BLOQUEADO (' + $razon + '): ' + $App + '. No se abren terminales, gestores de contrasenas ni herramientas de seguridad.') }
        if ($App -match '[\\/]|\.exe$') {
            if (-not $ConfirmadoPorUsuario) { throw 'Lanzar un programa por ruta equivale a ejecutar software: preguntar al usuario y repetir con -ConfirmadoPorUsuario.' }
            if (-not (Test-Path -LiteralPath $App)) { throw 'La ruta no existe.' }
            Start-Process -FilePath $App
            'OK lanzado por ruta: ' + $App
        } else {
            $c = @(Get-StartApps | Where-Object { $_.Name -like ('*' + $App + '*') })
            if ($c.Count -eq 0) { throw ('No hay aplicaciones del menu Inicio que coincidan con "' + $App + '".') }
            if ($c.Count -gt 1) { throw ('Nombre ambiguo; candidatas: ' + (($c | Select-Object -First 8 | ForEach-Object { $_.Name }) -join ' | ')) }
            Start-Process 'explorer.exe' ('shell:AppsFolder\' + $c[0].AppID)
            'OK lanzada: ' + $c[0].Name + ' (esperar 1-2 s y listar con -Cmd windows -Filtro)'
        }
    }
    'activate' {
        $null = Exigir-Ventana $Hwnd; Activar-Ventana $Hwnd; 'OK ventana al frente'
    }
    'tree' {
        $o = Observar $Hwnd
        ('HASH=' + $o.hash + ' ELEMENTOS=' + $o.lista.Count)
        # Estado adicional, como get_window_state de Codex: elemento enfocado, texto seleccionado y texto del documento.
        $f = Foco-En-Ventana $o.raiz
        if ($f -ne $null) {
            $fc = $f.Current
            ('FOCO: ' + ($fc.ControlType.ProgrammaticName -replace '^ControlType\.', '') + ' "' + $fc.Name + '" id=' + $fc.AutomationId + $(if ($fc.IsPassword) { ' [CONTRASENA]' } else { '' }))
            if (-not $fc.IsPassword) {
                try {
                    $tp = $f.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
                    $sel = ($tp.GetSelection() | ForEach-Object { $_.GetText(400) }) -join ' '
                    if ($sel) { 'SELECCION: ' + $sel }
                    $doc = $tp.DocumentRange.GetText(1500)
                    if ($doc) { 'DOCUMENTO: ' + ($doc -replace "\s+", ' ') }
                } catch { }
            }
        }
        $o.lineas
    }
    'shot' {
        $null = Exigir-Ventana $Hwnd
        if ($Out -eq '') { $Out = Join-Path $env:TEMP ('ui_shot_' + $Hwnd + '.png') }
        $ruta = [IO.Path]::GetFullPath($Out)
        if ($ruta -notlike ($env:TEMP + '*') -and -not ($env:UI_SHOT_DIR -and $ruta -like ($env:UI_SHOT_DIR.TrimEnd('\') + '\*'))) { throw 'La captura solo se guarda en %TEMP% o en la carpeta de UI_SHOT_DIR.' }
        $r = New-Object UiNative+RECT; [void][UiNative]::GetWindowRect([IntPtr]$Hwnd, [ref]$r)
        $w = $r.R - $r.L; $hh = $r.B - $r.T
        if ($w -le 0 -or $hh -le 0) { throw 'Ventana sin area visible (minimizada?).' }
        $bmp = New-Object System.Drawing.Bitmap $w, $hh
        $g = [System.Drawing.Graphics]::FromImage($bmp); $hdc = $g.GetHdc()
        $ok = [UiNative]::PrintWindow([IntPtr]$Hwnd, $hdc, 2); $g.ReleaseHdc($hdc); $g.Dispose()
        if (-not $ok) { $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size); $g.Dispose() }
        $bmp.Save($ruta, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        ('CAPTURA=' + $ruta + ' ' + $w + 'x' + $hh + ' metodo=' + $(if ($ok) { 'PrintWindow' } else { 'CopyFromScreen' }))
    }
    'invoke' {
        $el = Elemento-Observado $Hwnd; Exigir-Confirmacion $el
        $hecho = $false
        foreach ($p in @([System.Windows.Automation.InvokePattern]::Pattern, [System.Windows.Automation.TogglePattern]::Pattern, [System.Windows.Automation.SelectionItemPattern]::Pattern, [System.Windows.Automation.ExpandCollapsePattern]::Pattern)) {
            $pat = $null
            if ($el.TryGetCurrentPattern($p, [ref]$pat)) {
                if ($pat -is [System.Windows.Automation.InvokePattern]) { $pat.Invoke() } elseif ($pat -is [System.Windows.Automation.TogglePattern]) { $pat.Toggle() }
                elseif ($pat -is [System.Windows.Automation.SelectionItemPattern]) { $pat.Select() } else { $pat.Expand() }
                $hecho = $true; break
            }
        }
        if (-not $hecho) { throw 'El elemento no admite accion por accesibilidad; usar click por coordenadas (-Supervisado).' }
        'OK invocado: ' + $el.Current.Name + ' (reobservar con -Cmd tree)'
    }
    'settext' {
        $el = Elemento-Observado $Hwnd
        if ($el.Current.IsPassword) { throw 'Campo de contrasena: nunca se escribe en ellos.' }
        Exigir-Confirmacion $el
        $vp = $null
        if (-not $el.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$vp)) { throw 'El elemento no admite ValuePattern.' }
        if ($vp.Current.IsReadOnly) { throw 'Elemento de solo lectura.' }
        $vp.SetValue($Text); 'OK texto escrito en: ' + $el.Current.Name + ' (reobservar con -Cmd tree)'
    }
    'action' {
        # Acciones secundarias por accesibilidad, sin mouse: Expand, Collapse, Toggle, Select, ScrollUp, ScrollDown, ScrollLeft, ScrollRight
        $el = Elemento-Observado $Hwnd; Exigir-Confirmacion $el
        $a = $Name.ToLower()
        $pat = $null
        switch ($a) {
            'expand' { if ($el.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pat)) { $pat.Expand() } else { throw 'No admite Expand.' } }
            'collapse' { if ($el.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pat)) { $pat.Collapse() } else { throw 'No admite Collapse.' } }
            'toggle' { if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pat)) { $pat.Toggle() } else { throw 'No admite Toggle.' } }
            'select' { if ($el.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pat)) { $pat.Select() } else { throw 'No admite Select.' } }
            { $_ -in 'scrollup', 'scrolldown', 'scrollleft', 'scrollright' } {
                if (-not $el.TryGetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern, [ref]$pat)) { throw 'No admite desplazamiento por accesibilidad.' }
                $big = [System.Windows.Automation.ScrollAmount]::LargeIncrement; $dec = [System.Windows.Automation.ScrollAmount]::LargeDecrement; $none = [System.Windows.Automation.ScrollAmount]::NoAmount
                switch ($a) { 'scrollup' { $pat.Scroll($none, $dec) } 'scrolldown' { $pat.Scroll($none, $big) } 'scrollleft' { $pat.Scroll($dec, $none) } 'scrollright' { $pat.Scroll($big, $none) } }
            }
            default { throw 'Accion desconocida. Usar -Name Expand|Collapse|Toggle|Select|ScrollUp|ScrollDown|ScrollLeft|ScrollRight.' }
        }
        'OK accion ' + $Name + ' en: ' + $el.Current.Name + ' (reobservar con -Cmd tree)'
    }
    'scroll' {
        # Por coordenada con la rueda del mouse (supervisado). Para desplazar sin mouse usar -Cmd action -Name ScrollDown.
        Exigir-Supervisado 'scroll'
        $null = Exigir-Ventana $Hwnd; $p = Punto-Ventana $Hwnd $X $Y; Activar-Ventana $Hwnd
        [void][UiNative]::SetCursorPos($p.x, $p.y)
        if ($ScrollY -ne 0) { [UiNative]::mouse_event(0x0800, 0, 0, [uint32](-$ScrollY * 120 -band 0xFFFFFFFF), [UIntPtr]::Zero) }
        if ($ScrollX -ne 0) { [UiNative]::mouse_event(0x1000, 0, 0, [uint32]($ScrollX * 120 -band 0xFFFFFFFF), [UIntPtr]::Zero) }
        'OK desplazamiento (reobservar)'
    }
    'click' {
        Exigir-Supervisado 'click por coordenadas'
        $null = Exigir-Ventana $Hwnd; $p = Punto-Ventana $Hwnd $X $Y; Activar-Ventana $Hwnd
        $fl = Boton-Flags $Button
        [void][UiNative]::SetCursorPos($p.x, $p.y)
        for ($i = 0; $i -lt [Math]::Max(1, $Clicks); $i++) { [UiNative]::mouse_event($fl[0], 0, 0, 0, [UIntPtr]::Zero); [UiNative]::mouse_event($fl[1], 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60 }
        'OK clic ' + $Button + ' x' + $Clicks + ' en (' + $X + ',' + $Y + ') (reobservar)'
    }
    'drag' {
        Exigir-Supervisado 'drag'
        $null = Exigir-Ventana $Hwnd; $a = Punto-Ventana $Hwnd $X $Y; $b = Punto-Ventana $Hwnd $ToX $ToY; Activar-Ventana $Hwnd
        [void][UiNative]::SetCursorPos($a.x, $a.y); [UiNative]::mouse_event(0x02, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 120
        [void][UiNative]::SetCursorPos([int](($a.x + $b.x) / 2), [int](($a.y + $b.y) / 2)); Start-Sleep -Milliseconds 80
        [void][UiNative]::SetCursorPos($b.x, $b.y); Start-Sleep -Milliseconds 80; [UiNative]::mouse_event(0x04, 0, 0, 0, [UIntPtr]::Zero)
        'OK arrastre (reobservar)'
    }
    'type' {
        # type_text de Codex: escribe en el foco actual de la ventana. Se comprueba antes que el foco no sea una contrasena.
        Exigir-Supervisado 'type'
        $raiz = Exigir-Ventana $Hwnd; Activar-Ventana $Hwnd; Exigir-Foco-Seguro $raiz
        [UiNative]::TypeText($Text); 'OK texto tecleado (' + $Text.Length + ' caracteres) (reobservar)'
    }
    'keys' {
        Exigir-Supervisado 'keys'
        $raiz = Exigir-Ventana $Hwnd
        if ($Keys -match '(?i)(^|\+)\s*(win|windows|meta|cmd|command|super|os)\s*(\+|$)') { throw 'Prohibido: teclas con la tecla Windows.' }
        Activar-Ventana $Hwnd; Exigir-Foco-Seguro $raiz
        $partes = $Keys.ToLower().Split('+') | ForEach-Object { $_.Trim() }
        $codigos = foreach ($p in $partes) { if (-not $VK.ContainsKey($p)) { throw ('Tecla desconocida: ' + $p) }; [byte]$VK[$p] }
        foreach ($c in $codigos) { [UiNative]::keybd_event($c, 0, 0, [UIntPtr]::Zero) }
        [array]::Reverse($codigos); foreach ($c in $codigos) { [UiNative]::keybd_event($c, 0, 2, [UIntPtr]::Zero) }
        'OK teclas: ' + $Keys + ' (reobservar)'
    }
}
