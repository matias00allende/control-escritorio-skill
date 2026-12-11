"""test_mcp_desktop_guard.py - pruebas de mcp_desktop_guard.evaluar con un escritorio simulado.
Incluye la reproduccion del fallo del 2026-11-30 (texto escrito en la terminal de la sesion)."""
import importlib.util
import os
import sys

aqui = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("mcp_desktop_guard", os.path.join(aqui, "..", "hooks", "mcp_desktop_guard.py"))
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

TERM = {"titulo": "Calculadora multiplicacion", "clase": "CASCADIA_HOSTING_WINDOW_CLASS", "pid": 100, "exe": "windowsterminal.exe"}
CALC = {"titulo": "Calculadora", "clase": "ApplicationFrameWindow", "pid": 200, "exe": "applicationframehost.exe"}
FORM = {"titulo": "UIA-Prueba", "clase": "HwndWrapper[x]", "pid": 300, "exe": "powershell.exe"}  # app grafica hospedada en powershell
HOST = {"titulo": "Mi editor", "clase": "Chrome_WidgetWin_1", "pid": 400, "exe": "editor.exe"}     # antecesor de este proceso


def esc(fg=CALC, ventanas=None, defecto=CALC, en_punto=None, ancestros=()):
    return g.EscritorioFalso({"foreground": fg, "ventanas": ventanas if ventanas is not None else [TERM, CALC],
                              "defecto": defecto, "en_punto": en_punto or {}, "ancestros": list(ancestros)})


CASOS = [
    # nombre, entrada, escritorio, esperado (None, 'block', 'ask')
    ("Shortcut", {"shortcut": "win+r"}, esc(), "block"),
    ("Shortcut", {"shortcut": "ctrl+alt+delete"}, esc(), "block"),
    ("Shortcut", {"shortcut": "ctrl+c"}, esc(fg=CALC), None),
    ("Shortcut", {"shortcut": "ctrl+c"}, esc(fg=TERM), "block"),            # terminal al frente
    ("Shortcut", {"shortcut": "ctrl+c"}, esc(fg=HOST, ancestros=[400]), "block"),  # antecesora = terminal de la sesion
    ("Shortcut", {"shortcut": "ctrl+c"}, esc(fg=FORM), None),              # powershell GUI no es terminal
    ("App", {"mode": "launch", "name": "cmd"}, esc(), "block"),
    ("App", {"mode": "launch", "name": "KeePass"}, esc(), "block"),
    ("App", {"mode": "launch", "name": "Calculadora"}, esc(), None),
    ("App", {"mode": "launch_executable", "executable": "C:/p/x.exe"}, esc(), "ask"),
    # fallo real: el nombre coincide con el titulo de la terminal (el titulo se genera con el primer mensaje)
    ("App", {"mode": "switch", "name": "Calculadora"}, esc(ventanas=[TERM, CALC]), "block"),
    ("App", {"mode": "switch", "name": "Calculadora"}, esc(ventanas=[CALC]), None),
    ("App", {"mode": "resize", "name": "calculadora multiplicacion"}, esc(ventanas=[TERM]), "block"),
    ("App", {"mode": "switch", "name": "Bloc de notas"}, esc(ventanas=[TERM, CALC]), None),
    # herramientas de puntero: coordenadas obligatorias y ventana bajo el punto
    ("Type", {"text": "4*4=", "label": 12}, esc(), "block"),                # etiqueta: no verificable
    ("Click", {"label": 3}, esc(), "block"),
    ("Type", {"text": "4*4=", "loc": [500, 300]}, esc(en_punto={"500,300": CALC}), None),
    ("Type", {"text": "4*4=", "loc": [500, 300]}, esc(en_punto={"500,300": TERM}), "block"),  # reproduce el fallo
    ("Type", {"text": "4*4=", "loc": "[500, 300]"}, esc(en_punto={"500,300": TERM}), "block"),
    ("Type", {"text": "4*4=", "loc": "500,300"}, esc(en_punto={"500,300": TERM}), "block"),
    ("Click", {"loc": [10, 10]}, esc(defecto=HOST, ancestros=[400]), "block"),
    ("Click", {"loc": [10, 10]}, esc(defecto=FORM), None),
    # defecto visto en el escritorio real: explorer.exe es antecesor (lanzo la terminal) y no es una terminal
    ("Click", {"loc": [10, 10]}, esc(defecto={"titulo": "Escritorio", "clase": "Progman", "pid": 500, "exe": "explorer.exe"}, ancestros=[500]), None),
    ("Click", {"loc": [10, 10]}, esc(defecto={"titulo": "Carpeta", "clase": "CabinetWClass", "pid": 500, "exe": "explorer.exe"}, ancestros=[500]), None),
    ("Scroll", {"loc": [5, 5], "direction": "down"}, esc(defecto=TERM), "block"),
    ("Scroll", {"direction": "down"}, esc(), None),                         # sin posicion: sin punto que revisar
    ("Move", {"loc": [1, 1], "drag": True, "from_loc": [2, 2]}, esc(en_punto={"2,2": TERM}), "block"),
    ("MultiSelect", {"locs": [[1, 1], [2, 2]]}, esc(en_punto={"2,2": TERM}), "block"),
    ("MultiSelect", {"labels": [1, 2]}, esc(), "block"),
    ("MultiEdit", {"locs": [[1, 1, "a"], [2, 2, "b"]]}, esc(en_punto={"2,2": TERM}), "block"),
    ("MultiEdit", {"locs": [[1, 1, "a"], [2, 2, "b"]]}, esc(), None),
    ("Type", {"text": "password: abc", "loc": [1, 1]}, esc(), "ask"),
    ("Snapshot", {}, esc(fg=TERM), None),                                   # leer no se bloquea
    ("Screenshot", {}, esc(fg=TERM), None),
]

fallos = 0
for nombre, entrada, escritorio, esperado in CASOS:
    tipo, motivo = g.evaluar(nombre, entrada, escritorio)
    ok = tipo == esperado
    fallos += 0 if ok else 1
    print(("OK    " if ok else "FALLO ") + nombre + " " + str(entrada)[:60] + " -> " + str(tipo) + ("" if ok else " (esperado " + str(esperado) + ") " + motivo[:80]))
print("\nResultado: %d/%d OK%s" % (len(CASOS) - fallos, len(CASOS), "" if fallos else " TODOS PASAN"))
sys.exit(1 if fallos else 0)
