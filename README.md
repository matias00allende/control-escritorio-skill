# control-escritorio

Skill de [Claude Code](https://docs.claude.com/en/docs/claude-code/skills) para
operar aplicaciones de escritorio de Windows que no tienen API ni línea de
comandos (programas heredados, instaladores, herramientas gráficas). Trabaja
sobre una sola ventana, lee su estado, ejecuta una acción a la vez y verifica
el resultado antes de seguir.

Las prohibiciones y confirmaciones no dependen del modelo: están aplicadas en
el código del ayudante y del hook.

## Cómo funciona

- **Vía principal, `scripts/ui.ps1`:** usa UI Automation de Windows. Actúa sobre
  el elemento, no mueve el mouse, no roba el foco y no se interrumpe cuando el
  usuario escribe.
- **Vía de respaldo, Windows-MCP:** para aplicaciones sin accesibilidad (VB6,
  Java, Qt). Usa el mouse real, por lo que la skill exige coordenadas y el hook
  impide operar terminales.

Lo que el código rechaza: terminales y consolas (incluida la de la propia
sesión), el diálogo Ejecutar, la tecla Windows, diálogos de autenticación y
UAC, gestores de contraseñas, herramientas de seguridad y campos de
contraseña. Borrar datos, instalar software, enviar mensajes o pagar exigen
una confirmación explícita del usuario en el momento.

## Contenido

| Archivo | Qué trae |
|---|---|
| `control-escritorio/SKILL.md` | Instrucciones de la skill |
| `control-escritorio/scripts/ui.ps1` | Ayudante de UI Automation |
| `control-escritorio/scripts/contorno.ps1` | Dibuja un contorno alrededor de la ventana mientras la IA opera |
| `control-escritorio/scripts/autoprueba.ps1` | Abre un formulario propio y comprueba cada capacidad y cada rechazo |
| `control-escritorio/hooks/mcp_desktop_guard.py` | Hook `PreToolUse` para las herramientas de Windows-MCP |
| `control-escritorio/tests/test_mcp_desktop_guard.py` | 34 pruebas del hook sobre un escritorio simulado |

## Requisitos

Windows 10 u 11 con Windows PowerShell 5.1. Python 3.9 o superior solo para el
hook. Windows-MCP es opcional.

## Instalación

Como plugin de Claude Code, desde una sesión:

```
/plugin marketplace add matias00allende/claude-code-skills-toolkit
/plugin install control-escritorio@matias-allende
```

El plugin instala solo la skill, que se invoca como
`/control-escritorio:control-escritorio`; el hook de Windows-MCP se registra a
mano, como en el paso 2.

Por copia:

1. Copiar la carpeta `control-escritorio/` a
   `%USERPROFILE%\.claude\skills\control-escritorio\`.
2. Opcional, si se usa Windows-MCP: copiar `hooks/mcp_desktop_guard.py` a
   `~/.claude/hooks/`, respaldar `~/.claude/settings.json` y agregar a la lista
   `PreToolUse`:

```json
{ "matcher": "mcp__windows-mcp__.*", "hooks": [ { "type": "command", "command": "python \"$HOME/.claude/hooks/mcp_desktop_guard.py\"" } ] }
```

3. Comprobar:

```
powershell -NoProfile -STA -File scripts\autoprueba.ps1
python tests/test_mcp_desktop_guard.py
```

La autoprueba abre una ventana de prueba propia; las pruebas del hook no tocan
el escritorio.

## Límites

- No controla aplicaciones elevadas (administrador) ni el escritorio seguro de
  UAC.
- Algunas aplicaciones aceleradas por GPU salen en negro en la captura.
- Las aplicaciones sin accesibilidad solo se operan por coordenadas y con el
  usuario presente.

## Origen del método

El método (elegir una ventana, observar, una acción, reobservar; accesibilidad
antes que coordenadas) se tomó de la documentación pública del plugin
`computer-use` de Codex. No se copió código ni texto: `ui.ps1` es una
implementación propia sobre APIs documentadas de Windows.

## Autor

Matías Allende
[LinkedIn](https://www.linkedin.com/in/matiasallende/) · [GitHub](https://github.com/matias00allende)

## Licencia

MIT. Ver [LICENSE](LICENSE).
