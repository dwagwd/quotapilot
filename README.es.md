# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation: sabe cuánta cuota de Codex y Claude Code te queda antes de llegar al límite."></p>

> **¿Usas una versión anterior a la 0.11.0 (QuotaPilot)?** Actualiza ahora: las versiones antiguas ya no ven actualizaciones porque este repositorio cambió de nombre el 23/12/2026. Si la app no muestra ninguna, [descarga la última versión](https://github.com/dwagwd/coderation/releases/latest); en macOS ejecuta `brew update && brew upgrade dwagwd/quotapilot/quotapilot`. Después cierra la app y vuelve a abrirla. Si la compilaste desde el código fuente, descarga el código nuevo y vuelve a compilarla.

[![Version](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Sabe cuánta cuota de Codex y Claude Code te queda, cuándo se reinicia y qué agente usar después.** Gratis y de código abierto: tarjeta nativa en la barra de menús de macOS, app de bandeja para Windows y el comando `quotapilot` para macOS, Linux y Windows. Sin cuenta, sin telemetría.

- **Todos los límites de un vistazo.** Las cuotas de 5 horas y semanales de Codex y Claude Code, con porcentaje restante y cuenta atrás hasta el reinicio. También Antigravity, Grok Build Teams, Gemini CLI y Grok Build TUI.
- **Previsión de ritmo y avisos.** Consumo por hora, cuánto te quedará al reiniciar, un aviso antes de quedarte sin cuota y otro cuando la cuota se reinicia.
- **Presupuesto por modelo.** Cuánto de la cuota compartida de Codex usó cada modelo y cuántos turnos te quedan, aproximadamente (nuevo en 0.10.0).
- **Cambia al agente con margen.** El enrutador indica qué agente aún tiene cuota (`quotapilot route review`).
- **Pilot, un pequeño compañero.** Un avión de papel cuyo ánimo sigue tu cuota, con una tarjeta para compartir cuando la cuota se reinicia.
- **Privado por defecto.** Lee el uso en tu equipo y nunca lee ni envía tus credenciales. El envío anónimo es opcional y te muestra los datos antes de enviarlos.

<img src="assets/screenshot-card.png" width="380" alt="Coderation">

## Inicio rápido

macOS y Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows (PowerShell, sin permisos de administrador):

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

Después ejecuta `quotapilot status`. En macOS, `quotapilot open --link` abre la app de la barra de menús; en Windows la app de bandeja se abre tras la instalación. La interfaz está disponible en español.

La documentación completa (Homebrew, lista de funciones, desinstalación) está en el [README en inglés](README.md).

[Sitio web](https://aiquotawatch.pages.dev/es/) · [Privacidad](PRIVACY.md) · [Licencia MIT](LICENSE)

Proyecto comunitario no oficial, sin relación con OpenAI, Anthropic, Google ni xAI ni respaldado por ellos.
