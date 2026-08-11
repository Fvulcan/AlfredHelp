#!/bin/bash
# AlfredHelp – bringt die Veröffentlichungsunterlagen an ihren Platz.
#
# GitHub erkennt seine Dateien nur im Wurzelverzeichnis und unter `.github/`.
# Dieses Skript kopiert sie dorthin. Es zeigt vorher, was es tun würde, und tut
# es erst nach einem ausdrücklichen `ja`. Gelöscht wird nichts.
#
# GitHub-FVulcan
set -euo pipefail

HIER="$(cd "$(dirname "$0")" && pwd)"
WURZEL="$(cd "$HIER/.." && pwd)"
cd "$WURZEL"

blau()  { printf '\033[0;36m%s\033[0m\n' "$1"; }
gruen() { printf '\033[0;32m%s\033[0m\n' "$1"; }
warn()  { printf '\033[0;33m%s\033[0m\n' "$1"; }

echo
blau "AlfredHelp – Unterlagen für die Veröffentlichung bereitstellen"
echo   "Projekt: $WURZEL"
echo

# ── Was ansteht ──────────────────────────────────────────────────────────────

DATEIEN=(README.md LICENSE CHANGELOG.md CONTRIBUTING.md CODE_OF_CONDUCT.md SECURITY.md .gitattributes)

echo "Es wird kopiert:"
for datei in "${DATEIEN[@]}"; do
  if [ -e "$WURZEL/$datei" ]; then
    echo "  GitHub/$datei  →  $datei   (vorhandene Datei wird ersetzt)"
  else
    echo "  GitHub/$datei  →  $datei"
  fi
done
echo "  GitHub/.github/  →  .github/   (Abläufe, Issue- und PR-Vorlagen)"
echo

VERSCHIEBE_DOKU=0
if [ -f "$WURZEL/README.md" ] && [ ! -f "$WURZEL/docs/Technische-Dokumentation.md" ]; then
  VERSCHIEBE_DOKU=1
  echo "Vorher wird gesichert:"
  echo "  README.md  →  docs/Technische-Dokumentation.md"
  echo "  (die bisherige README ist die technische Dokumentation und bleibt"
  echo "   vollständig erhalten – die neue Startseite verlinkt sie)"
  echo
elif [ -f "$WURZEL/docs/Technische-Dokumentation.md" ]; then
  warn "docs/Technische-Dokumentation.md liegt bereits vor – die bisherige"
  warn "README.md wird deshalb NICHT noch einmal dorthin verschoben, sondern"
  warn "ersetzt. Falls daran zwischenzeitlich gearbeitet wurde: abbrechen."
  echo
fi

if git -C "$WURZEL" rev-parse --git-dir >/dev/null 2>&1; then
  if [ -n "$(git -C "$WURZEL" status --porcelain 2>/dev/null)" ]; then
    warn "Hinweis: Im Arbeitsverzeichnis liegen noch nicht eingecheckte Änderungen."
    warn "Ein Rückweg über git ist damit unbequemer. Das ist kein Hindernis."
    echo
  fi
fi

# ── Nachfragen ───────────────────────────────────────────────────────────────

printf 'Fortfahren? Bitte "ja" eingeben: '
read -r ANTWORT
if [ "$ANTWORT" != "ja" ]; then
  echo "Abgebrochen. Es wurde nichts verändert."
  exit 0
fi
echo

# ── Tun ──────────────────────────────────────────────────────────────────────

if [ "$VERSCHIEBE_DOKU" = "1" ]; then
  mkdir -p "$WURZEL/docs"
  mv "$WURZEL/README.md" "$WURZEL/docs/Technische-Dokumentation.md"
  echo "  ✓ README.md → docs/Technische-Dokumentation.md"
fi

for datei in "${DATEIEN[@]}"; do
  cp "$HIER/$datei" "$WURZEL/$datei"
  echo "  ✓ $datei"
done

mkdir -p "$WURZEL/.github"
cp -R "$HIER/.github/." "$WURZEL/.github/"
echo "  ✓ .github/ (Abläufe, Issue- und PR-Vorlagen)"

# Ordner für Bildschirmfotos anlegen. Ein leerer Ordner überlebt git nicht,
# deshalb ein Platzhalter mit Erklärung statt eines .gitkeep ohne Inhalt.
mkdir -p "$WURZEL/docs/bilder"
if [ ! -f "$WURZEL/docs/bilder/LIESMICH.md" ]; then
  cat > "$WURZEL/docs/bilder/LIESMICH.md" <<'PLATZHALTER'
# Bilder

`overlay.png` bindet die README ein und wird zusätzlich als Vorschaubild des
Repositorys gebraucht (1280 × 640 px).

Was darauf zu sehen sein sollte: das Overlay im Betrieb – links das mitlaufende
Gespräch mit deutscher Übersetzung, rechts eine Antwortkarte. Solange die Datei
fehlt, zeigt GitHub an der Stelle nichts an; der übrige Text bleibt heil.
PLATZHALTER
  echo "  ✓ docs/bilder/ (Platzhalter für das Bildschirmfoto)"
fi

# ── Danach ───────────────────────────────────────────────────────────────────

echo
gruen "Fertig. Die Unterlagen liegen jetzt dort, wo GitHub sie erwartet."
echo
echo "Was noch offen ist:"
echo
# Nur die Dateien, die GitHub wirklich anzeigt – die Vorlagen in GitHub/ sind
# Kopiervorlagen und bleiben absichtlich, wie sie sind.
grep -rln "TODO-KONTAKT" "$WURZEL" --include="*.md" \
     --exclude-dir=GitHub --exclude-dir=.build --exclude-dir=.git 2>/dev/null \
  | sed "s|^$WURZEL/|  · Kontaktadresse eintragen in: |" || true
[ -f "$WURZEL/docs/bilder/overlay.png" ] \
  || echo "  · Bildschirmfoto ablegen unter: docs/bilder/overlay.png"
echo "  · Fassungsnummer prüfen in: Resources/Info.plist"
echo
echo "Der vollständige Ablauf steht in:"
echo "  GitHub/Release/Release-Checkliste.md"
echo
echo "Dieses Skript veröffentlicht nichts. Es wurde weder committet noch"
echo "gepusht – das bleibt dein Schritt."
echo
