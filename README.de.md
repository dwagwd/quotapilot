# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · **Deutsch**

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation: Wissen, wie viel Codex- und Claude-Code-Kontingent übrig ist, bevor das Limit erreicht ist."></p>

> **Nutzt du eine Version vor 0.11.0 (QuotaPilot)?** Bitte jetzt aktualisieren: Ältere Versionen sehen keine Updates mehr, weil dieses Repository am 23.12.2026 umbenannt wurde. Zeigt deine App kein Update an, [lade die neueste Version herunter](https://github.com/dwagwd/coderation/releases/latest); unter macOS führe `brew update && brew upgrade dwagwd/quotapilot/quotapilot` aus. Danach die App beenden und neu öffnen. Hast du sie aus dem Quellcode gebaut, hol dir den neuen Quellcode und baue sie erneut.

[![Version](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Wissen, wie viel Codex- und Claude-Code-Kontingent übrig ist, wann es zurückgesetzt wird und welcher Agent als Nächstes dran ist.** Kostenlos und Open Source: native Karte in der macOS-Menüleiste, Taskleisten-App für Windows und der Befehl `quotapilot` für macOS, Linux und Windows. Kein Konto, keine Telemetrie.

- **Alle Limits auf einen Blick.** Die 5-Stunden- und Wochenkontingente von Codex und Claude Code mit verbleibendem Anteil und Countdown bis zum Zurücksetzen. Optional auch Antigravity, Grok Build Teams, Gemini CLI und Grok Build TUI.
- **Tempoprognose und Hinweise.** Verbrauch pro Stunde, was beim Zurücksetzen übrig sein wird, ein Hinweis, bevor es knapp wird, und einer, sobald das Kontingent zurückgesetzt ist.
- **Budget nach Modell.** Wie viel des gemeinsamen Codex-Kontingents jedes Modell verbraucht hat und wie viele Runden ungefähr noch bleiben (neu in 0.10.0).
- **Zum Agenten mit Spielraum wechseln.** Der Router zeigt, welcher Agent noch Kontingent hat (`quotapilot route review`).
- **Pilot, ein kleiner Begleiter.** Ein Papierflieger, dessen Laune deinem Kontingent folgt, mit einer Teilen-Karte, wenn das Kontingent zurückgesetzt wird.
- **Standardmäßig privat.** Die Nutzung wird lokal gelesen; Anmeldedaten werden nie gelesen oder gesendet. Das anonyme Teilen ist optional und zeigt die Daten vor dem Senden an.

<img src="assets/screenshot-card.png" width="380" alt="Coderation">

## Schnellstart

macOS und Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows (PowerShell, keine Administratorrechte nötig):

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

Führe danach `quotapilot status` aus. Unter macOS startet `quotapilot open --link` die Menüleisten-App; unter Windows startet die Taskleisten-App nach der Installation. Die Oberfläche gibt es auf Deutsch.

Die vollständige Dokumentation (Homebrew, Funktionsliste, Deinstallation) steht im [englischen README](README.md).

[Website](https://aiquotawatch.pages.dev/de/) · [Datenschutz](PRIVACY.md) · [MIT-Lizenz](LICENSE)

Inoffizielles Community-Projekt, weder mit OpenAI, Anthropic, Google oder xAI verbunden noch von ihnen unterstützt.
