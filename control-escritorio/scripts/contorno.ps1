# contorno.ps1 - indicador visual de que la IA esta operando una ventana: borde azul alrededor de ella.
# Lo lanza ui.ps1 en segundo plano en cada comando sobre una ventana; no roba el foco y deja pasar los clics.
# Se cierra solo cuando pasan -Ms milisegundos sin nuevas acciones o cuando la ventana desaparece.
param([long]$Hwnd, [int]$Ms = 2500)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class ContornoNativo {
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
}
'@
$stamp = Join-Path $env:TEMP ('ui_contorno_' + $Hwnd + '.txt')
$pidf = Join-Path $env:TEMP ('ui_contorno_' + $Hwnd + '.pid')
Set-Content -Path $pidf -Value $PID -Encoding ASCII
$grosor = 5
function Leer-Marca {
    try { $p = (Get-Content -Path $stamp -TotalCount 1 -ErrorAction Stop) -split ','; return [pscustomobject]@{ t = [int64]$p[0]; l = [double]$p[1]; top = [double]$p[2]; w = [double]$p[3]; h = [double]$p[4] } } catch { return $null }
}
$m = Leer-Marca
if ($m -eq $null) { exit 0 }
$azul = [System.Windows.Media.Color]::FromRgb(45, 145, 255)
$w = New-Object System.Windows.Window
$w.Title = ''; $w.WindowStyle = 'None'; $w.AllowsTransparency = $true; $w.Background = [System.Windows.Media.Brushes]::Transparent
$w.Topmost = $true; $w.ShowInTaskbar = $false; $w.ShowActivated = $false; $w.ResizeMode = 'NoResize'
$b = New-Object System.Windows.Controls.Border
$b.BorderBrush = New-Object System.Windows.Media.SolidColorBrush $azul
$b.BorderThickness = New-Object System.Windows.Thickness $grosor
$b.CornerRadius = New-Object System.Windows.CornerRadius 8
$sombra = New-Object System.Windows.Media.Effects.DropShadowEffect
$sombra.Color = $azul; $sombra.BlurRadius = 18; $sombra.ShadowDepth = 0; $sombra.Opacity = 0.9
$b.Effect = $sombra
$w.Content = $b
function Colocar($mm) {
    $w.Left = $mm.l - $grosor; $w.Top = $mm.top - $grosor; $w.Width = $mm.w + 2 * $grosor; $w.Height = $mm.h + 2 * $grosor
}
Colocar $m
$w.Add_SourceInitialized({
    # Transparente a los clics (0x20), sin activacion (0x08000000) y fuera de Alt+Tab (0x80).
    $h = (New-Object System.Windows.Interop.WindowInteropHelper($w)).Handle
    $ex = [ContornoNativo]::GetWindowLong($h, -20)
    [void][ContornoNativo]::SetWindowLong($h, -20, ($ex -bor 0x20 -bor 0x08000000 -bor 0x80))
})
$t = New-Object System.Windows.Threading.DispatcherTimer
$t.Interval = [TimeSpan]::FromMilliseconds(150)
$t.Add_Tick({
    $mm = Leer-Marca
    $vencido = ($mm -eq $null) -or ((([DateTime]::UtcNow.Ticks - $mm.t) / 10000) -gt $Ms)
    if ($vencido -or -not [ContornoNativo]::IsWindow([IntPtr]$Hwnd)) { $t.Stop(); $w.Close(); return }
    Colocar $mm
})
$w.Add_Closed({ [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() })
$w.Show()
$t.Start()
[System.Windows.Threading.Dispatcher]::Run()
Remove-Item -Path $pidf -ErrorAction SilentlyContinue
