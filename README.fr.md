# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · **Français** · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation : sachez combien de quota Codex et Claude Code il vous reste avant d’atteindre la limite."></p>

> **Vous utilisez une version antérieure à la 0.11.0 (QuotaPilot) ?** Mettez à jour maintenant : les anciennes versions ne voient plus les mises à jour, car ce dépôt a été renommé le 23/12/2026. Si l’app n’en affiche aucune, [téléchargez la dernière version](https://github.com/dwagwd/coderation/releases/latest) ; sur macOS, lancez `brew update && brew upgrade dwagwd/quotapilot/quotapilot`. Quittez ensuite l’app et rouvrez-la. Si vous l’avez compilée depuis les sources, récupérez les nouvelles sources et recompilez-la.

[![Version](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Sachez combien de quota Codex et Claude Code il vous reste, quand il se réinitialise et quel agent utiliser ensuite.** Gratuit et open source : carte native dans la barre des menus de macOS, app dans la zone de notification de Windows et commande `quotapilot` pour macOS, Linux et Windows. Sans compte, sans télémétrie.

- **Toutes les limites d’un coup d’œil.** Les quotas de 5 heures et hebdomadaires de Codex et Claude Code, avec le pourcentage restant et le compte à rebours avant réinitialisation. Ajoutez aussi Antigravity, Grok Build Teams, Gemini CLI et Grok Build TUI.
- **Prévision du rythme et alertes.** Consommation par heure, ce qui restera à la réinitialisation, une alerte avant d’être à court et une autre quand le quota se réinitialise.
- **Budget par modèle.** La part du quota Codex partagé utilisée par chaque modèle et le nombre approximatif de tours restants (nouveau dans 0.10.0).
- **Passez à l’agent qui a de la marge.** Le routeur indique quel agent a encore du quota (`quotapilot route review`).
- **Pilot, un petit compagnon.** Un avion en papier dont l’humeur suit votre quota, avec une carte à partager quand le quota se réinitialise.
- **Privé par défaut.** L’usage est lu sur votre machine ; vos identifiants ne sont jamais lus ni envoyés. Le partage anonyme est facultatif et vous montre les données avant tout envoi.

<img src="assets/screenshot-card.png" width="380" alt="Coderation">

## Démarrage rapide

macOS et Linux :

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows (PowerShell, sans droits administrateur) :

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

Lancez ensuite `quotapilot status`. Sur macOS, `quotapilot open --link` ouvre l’app de la barre des menus ; sur Windows, l’app de la zone de notification démarre après l’installation. L’interface est disponible en français.

La documentation complète (Homebrew, liste des fonctions, désinstallation) se trouve dans le [README en anglais](README.md).

[Site web](https://aiquotawatch.pages.dev/fr/) · [Confidentialité](PRIVACY.md) · [Licence MIT](LICENSE)

Projet communautaire non officiel, ni affilié à OpenAI, Anthropic, Google ou xAI, ni approuvé par eux.
