#!/usr/bin/env python3
"""
mcp_desktop_guard.py - hook PreToolUse para las herramientas de Windows-MCP (mcp__windows-mcp__*).

Hace cumplir en codigo las prohibiciones de la skill control-escritorio (metodo tomado del plugin
computer-use de Codex) y corrige un fallo real visto el 2026-11-30: el modelo cambio de ventana por
nombre, la ventana que coincidio fue la terminal de Claude Code (su titulo se genera con el primer
mensaje del usuario) y escribio el texto en el cuadro de entrada de la propia sesion.

Reglas:
  - Shortcut: sin tecla Windows ni atajos de seguridad del sistema; con una terminal en primer plano, bloqueado.
  - App: sin terminales, Ejecutar, gestores de contrasenas ni herramientas de seguridad; switch o resize por
    nombre se bloquean si el nombre coincide con el titulo de una terminal; launch_executable pide confirmacion.
  - Click, Type, Scroll, Move, MultiSelect, MultiEdit: se exigen coordenadas (loc/locs) y no etiquetas
    (las etiquetas viven en la memoria del servidor y no se pueden verificar). Para cada punto se consulta a
    Windows que ventana hay debajo; si es una terminal, se bloquea.
  - Type: un texto con aspecto de credencial pide confirmacion.
Una terminal es: clase de consola, programa de terminal conocido, o antecesora de este proceso (la que aloja
la sesion). Un fallo interno no bloquea. Pruebas: test_mcp_desktop_guard.py (escritorio simulado).
"""
import json
import os
import re
import sys

WIN_KEY = re.compile(r"(?i)(^|[+\s,-])(win|windows|meta|cmd|command|super|os|lwin|rwin)([+\s,-]|$)")
SHORTCUTS_PROHIBIDOS = re.compile(r"(?i)ctrl\W*alt\W*(del|delete|supr)|ctrl\W*shift\W*esc")
APP_BLOQUEADA = re.compile(
    r"(?i)\b(cmd|command prompt|s[ií]mbolo del sistema|powershell|pwsh|windows terminal|terminal|wt|conhost|bash|wsl|"
    r"ejecutar|run dialog|regedit|registry editor|editor del registro|mmc|msconfig|gpedit|secpol|taskmgr|"
    r"administrador de tareas|task manager|keepass|1password|bitwarden|lastpass|dashlane|nordpass|keeper|roboform|"
    r"seguridad de windows|windows security|defender|bitdefender|malwarebytes|avast|eset|cylance|control de cuentas|uac)\b")
CLASE_TERMINAL = re.compile(r"ConsoleWindowClass|CASCADIA|PseudoConsole|mintty|VirtualConsole")
EXE_TERMINAL = {"windowsterminal.exe", "openconsole.exe", "conhost.exe", "wt.exe", "wezterm-gui.exe", "alacritty.exe",
                "mintty.exe", "kitty.exe", "tabby.exe", "hyper.exe", "cmd.exe", "wsl.exe", "wslhost.exe", "bash.exe"}
NO_ANFITRION = {"explorer.exe", "svchost.exe", "services.exe", "wininit.exe", "winlogon.exe", "userinit.exe", "dwm.exe",
                "sihost.exe", "taskhostw.exe", "runtimebroker.exe", "applicationframehost.exe", "shellexperiencehost.exe"}
HERRAMIENTAS_PUNTERO = {"Click", "Type", "Scroll", "Move", "MultiSelect", "MultiEdit"}


# ----------------------------------------------------------------------------- escritorio
class EscritorioFalso:
    """Escritorio simulado para pruebas: dict con foreground, ventanas, en_punto, ancestros."""

    def __init__(self, d):
        self.d = d

    def ancestros(self):
        return set(self.d.get("ancestros", []))

    def primer_plano(self):
        return self.d.get("foreground")

    def ventanas(self):
        return self.d.get("ventanas", [])

    def en_punto(self, x, y):
        return self.d.get("en_punto", {}).get("%d,%d" % (x, y)) or self.d.get("defecto")


class EscritorioReal:
    def __init__(self):
        import ctypes
        from ctypes import wintypes as wt
        self.ct, self.wt = ctypes, wt
        self.u = ctypes.WinDLL("user32", use_last_error=True)
        self.k = ctypes.WinDLL("kernel32", use_last_error=True)
        self.u.GetForegroundWindow.restype = wt.HWND
        self.u.WindowFromPoint.argtypes = [wt.POINT]
        self.u.WindowFromPoint.restype = wt.HWND
        self.u.GetAncestor.argtypes = [wt.HWND, wt.UINT]
        self.u.GetAncestor.restype = wt.HWND
        self.u.GetWindowTextLengthW.argtypes = [wt.HWND]
        self.u.GetWindowTextW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
        self.u.GetClassNameW.argtypes = [wt.HWND, wt.LPWSTR, ctypes.c_int]
        self.u.GetWindowThreadProcessId.argtypes = [wt.HWND, ctypes.POINTER(wt.DWORD)]
        self.u.IsWindowVisible.argtypes = [wt.HWND]
        self.k.OpenProcess.restype = wt.HANDLE
        self.k.CreateToolhelp32Snapshot.restype = wt.HANDLE

    def _info(self, h):
        if not h:
            return None
        ct, wt = self.ct, self.wt
        n = self.u.GetWindowTextLengthW(h)
        tb = ct.create_unicode_buffer(n + 1)
        self.u.GetWindowTextW(h, tb, n + 1)
        cb = ct.create_unicode_buffer(256)
        self.u.GetClassNameW(h, cb, 256)
        pid = wt.DWORD()
        self.u.GetWindowThreadProcessId(h, ct.byref(pid))
        exe = ""
        ph = self.k.OpenProcess(0x1000, False, pid.value)
        if ph:
            buf = ct.create_unicode_buffer(1024)
            sz = wt.DWORD(1024)
            if self.k.QueryFullProcessImageNameW(ph, 0, buf, ct.byref(sz)):
                exe = os.path.basename(buf.value).lower()
            self.k.CloseHandle(ph)
        return {"titulo": tb.value, "clase": cb.value, "pid": pid.value, "exe": exe}

    def ancestros(self):
        ct, wt = self.ct, self.wt

        class PE(ct.Structure):
            _fields_ = [("dwSize", wt.DWORD), ("cntUsage", wt.DWORD), ("th32ProcessID", wt.DWORD),
                        ("th32DefaultHeapID", ct.c_void_p), ("th32ModuleID", wt.DWORD), ("cntThreads", wt.DWORD),
                        ("th32ParentProcessID", wt.DWORD), ("pcPriClassBase", ct.c_long), ("dwFlags", wt.DWORD),
                        ("szExeFile", wt.WCHAR * 260)]
        padre = {}
        snap = self.k.CreateToolhelp32Snapshot(0x2, 0)
        e = PE()
        e.dwSize = ct.sizeof(PE)
        ok = self.k.Process32FirstW(snap, ct.byref(e))
        while ok:
            padre[e.th32ProcessID] = e.th32ParentProcessID
            ok = self.k.Process32NextW(snap, ct.byref(e))
        self.k.CloseHandle(snap)
        res, p = set(), os.getpid()
        for _ in range(16):
            p = padre.get(p)
            if not p or p in res:
                break
            res.add(p)
        return res

    def primer_plano(self):
        return self._info(self.u.GetForegroundWindow())

    def ventanas(self):
        out = []
        ct, wt = self.ct, self.wt
        proto = ct.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)

        def cb(h, _):
            if self.u.IsWindowVisible(h):
                i = self._info(h)
                if i and i["titulo"]:
                    out.append(i)
            return True
        self.u.EnumWindows(proto(cb), 0)
        return out

    def en_punto(self, x, y):
        h = self.u.WindowFromPoint(self.wt.POINT(int(x), int(y)))
        raiz = self.u.GetAncestor(h, 2) if h else None
        return self._info(raiz or h)


def es_terminal(info, ancestros):
    if not info:
        return False
    if CLASE_TERMINAL.search(info.get("clase") or ""):
        return True
    exe = (info.get("exe") or "").lower()
    if exe in EXE_TERMINAL:
        return True
    # Antecesor = la aplicacion que aloja esta sesion. Se excluyen los procesos del sistema y el Explorador: lanzan
    # la terminal, pero sus ventanas (escritorio, barra de tareas, Explorador de archivos) no son una terminal.
    if exe in NO_ANFITRION:
        return False
    return info.get("pid") in ancestros


# ----------------------------------------------------------------------------- reglas
def _pares(v):
    """Extrae pares (x, y) de loc, locs o MultiEdit: [x,y], [[x,y],...], [[x,y,texto],...] o una cadena."""
    if v is None or v == "":
        return []
    if isinstance(v, str):
        try:
            v = json.loads(v)
        except ValueError:
            n = [int(x) for x in re.findall(r"-?\d+", v)]
            return [(n[i], n[i + 1]) for i in range(0, len(n) - 1, 2)]
    if isinstance(v, (list, tuple)):
        if len(v) >= 2 and all(isinstance(a, (int, float)) for a in v[:2]):
            return [(int(v[0]), int(v[1]))]
        res = []
        for it in v:
            res += _pares(it)
        return res
    return []


def evaluar(nombre, entrada, esc):
    """Devuelve (None, '') si se permite, ('block', motivo) o ('ask', motivo)."""
    if nombre == "Shortcut":
        atajo = str(entrada.get("shortcut") or "")
        if WIN_KEY.search(atajo):
            return "block", "Prohibido: atajos con la tecla Windows (" + atajo + ")."
        if SHORTCUTS_PROHIBIDOS.search(atajo):
            return "block", "Prohibido: atajo de seguridad del sistema (" + atajo + ")."
        if es_terminal(esc.primer_plano(), esc.ancestros()):
            return "block", "La ventana en primer plano es una terminal (posiblemente esta misma sesion): el atajo " + atajo + " iria a ella. Activar primero la ventana objetivo con un clic por coordenadas y verificar con Screenshot."

    if nombre == "App":
        modo = str(entrada.get("mode") or "launch")
        objetivo = " ".join(str(entrada.get(k) or "") for k in ("name", "executable"))
        if APP_BLOQUEADA.search(objetivo):
            return "block", "Prohibido: terminales, dialogo Ejecutar, gestores de contrasenas, herramientas de seguridad o del sistema (" + objetivo.strip() + ")."
        if modo in ("switch", "resize"):
            nm = str(entrada.get("name") or "").strip().lower()
            if nm:
                anc = esc.ancestros()
                for w in esc.ventanas():
                    t = (w.get("titulo") or "").lower()
                    if t and es_terminal(w, anc) and (nm in t or t in nm):
                        return "block", "El nombre '" + nm + "' coincide con el titulo de una terminal ('" + (w.get("titulo") or "") + "'): cambiar de ventana por nombre podria activarla y escribir ahi. Usar Snapshot y actuar por coordenadas sobre la ventana objetivo."
        if modo == "launch_executable":
            return "ask", "Se va a ejecutar un programa por ruta (" + str(entrada.get("executable") or "") + "). Confirmar solo si es un programa ya instalado y esperado; instalar o ejecutar software nuevo exige su confirmacion."

    if nombre in HERRAMIENTAS_PUNTERO:
        usa_etiqueta = entrada.get("label") is not None or bool(entrada.get("labels"))
        puntos = _pares(entrada.get("loc")) + _pares(entrada.get("locs")) + _pares(entrada.get("from_loc"))
        if usa_etiqueta and not puntos:
            return "block", "Usar coordenadas (loc o locs) y no etiquetas (label): las etiquetas no se pueden verificar y una apunto a la terminal de esta sesion. Las coordenadas salen del Snapshot (centro del elemento)."
        if puntos:
            anc = esc.ancestros()
            for x, y in puntos:
                if es_terminal(esc.en_punto(x, y), anc):
                    return "block", "El punto (%d,%d) cae sobre una terminal (posiblemente esta misma sesion). No se actua sobre terminales; verificar la ventana al frente con Screenshot." % (x, y)

    if nombre == "Type":
        texto = json.dumps(entrada, ensure_ascii=False)
        if re.search(r"(?i)(password|contrase[nñ]a|passwd|clave secreta|api[_ -]?key|token)\s*[:=]", texto):
            return "ask", "El texto a escribir parece contener una credencial. Escribir secretos en una aplicacion cuenta como transmitirlos: confirmar con el usuario."
    return None, ""


def main():
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace") or "{}")
    except ValueError:
        return
    herramienta = str(data.get("tool_name") or "")
    if not herramienta.startswith("mcp__windows-mcp__"):
        return
    entrada = data.get("tool_input") or {}
    if not isinstance(entrada, dict):
        return
    falso = os.environ.get("MCP_DESKTOP_GUARD_FAKE")  # solo para pruebas
    esc = EscritorioFalso(json.loads(falso)) if falso else EscritorioReal()
    try:
        tipo, motivo = evaluar(herramienta.split("__")[-1], entrada, esc)
    except Exception:
        return  # un fallo interno no bloquea
    if tipo == "block":
        sys.stderr.write("[BLOQUEO mcp_desktop_guard] " + motivo + "\n")
        sys.exit(2)
    if tipo == "ask":
        sys.stdout.write(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "ask", "permissionDecisionReason": motivo}}))


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception:
        pass
    sys.exit(0)
