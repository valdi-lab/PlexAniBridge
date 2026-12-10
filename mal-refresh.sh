#!/usr/bin/env bash
# Rinnova il refresh token MyAnimeList scritto in data/config.yaml: niente browser, niente riavvio.
# Pensato per girare da cron una volta a settimana (vedi README.md, "Rinnovo automatico del token MAL").
#
# Perché serve: per MAL un refresh token dura un mese; quello che si ottiene rinnovandolo vale un mese
# da quando lo si riceve, e il vecchio resta valido fino alla sua scadenza
# (https://myanimelist.net/apiconfig/references/authorization).
# AniBridge rinnova il token mentre gira ma lo tiene solo in memoria, e all'avvio rilegge quello del file:
# così il token nel file non ha mai più di una settimana e qualsiasi riavvio funziona.
# AniBridge legge il file solo all'avvio, quindi aggiornarlo non disturba il container in funzione.
#
# Uso:  bash ~/PlexAniBridge/mal-refresh.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${CONFIG:-$SCRIPT_DIR/data/config.yaml}"
# Client ID usato da AniBridge quando in config.yaml non ce n'è uno (token creato con il loro pulsante)
DEFAULT_CLIENT_ID="b11a4e1ead0db8142268906b4bb676a4"

log() { echo "$(date '+%F %T') $*"; }
die() { echo "$(date '+%F %T') Errore: $*" >&2; exit 1; }

command -v curl >/dev/null || die "manca curl (sudo apt install curl)."
[[ -f "$CONFIG" ]] || die "non trovo $CONFIG."

# Valore di una chiave (non commentata) dentro il blocco "mal:" di config.yaml, senza virgolette.
mal_value() {
  awk -v key="$1" '
    function lead(s) { match(s, /^ */); return substr(s, 1, RLENGTH) }
    {
      line = $0
      if (inmal && line !~ /^[[:space:]]*$/ && line !~ /^[[:space:]]*#/ && length(lead(line)) <= length(malpre)) inmal = 0
      if (!inmal && !seen && line ~ /^[[:space:]]*mal:[[:space:]]*$/) { inmal = 1; seen = 1; malpre = lead(line); next }
      if (inmal && line ~ ("^[[:space:]]*" key ":")) {
        v = line
        sub("^[[:space:]]*" key ":[[:space:]]*", "", v)
        if (v ~ /^"/)          { sub(/^"/, "", v); sub(/".*$/, "", v) }
        else if (v ~ /^\047/)  { sub(/^\047/, "", v); sub(/\047.*$/, "", v) }
        else                   { sub(/[[:space:]]+#.*$/, "", v); sub(/[[:space:]]+$/, "", v) }
        print v
        exit
      }
    }' "$CONFIG"
}

TOKEN="$(mal_value token)"
CLIENT_ID="$(mal_value client_id)"
CLIENT_ID="${CLIENT_ID:-$DEFAULT_CLIENT_ID}"

[[ -n "$TOKEN" && "$TOKEN" != INCOLLA_QUI* ]] || die "in $CONFIG non c'è ancora un token MAL: crealo prima con mal-token.sh."
[[ "$CLIENT_ID" =~ ^[A-Za-z0-9]+$ ]] || die "client_id non valido in $CONFIG."

# Il token passa a curl dallo standard input, così non compare nell'elenco dei processi.
RESPONSE="$(printf '%s' "$TOKEN" | curl -sS --max-time 60 -X POST "https://myanimelist.net/v1/oauth2/token" \
  --data-urlencode "client_id=${CLIENT_ID}" \
  --data-urlencode "grant_type=refresh_token" \
  --data-urlencode "refresh_token@-")" || die "richiesta a MyAnimeList non riuscita (rete?). $CONFIG non è stato modificato."

NEW_TOKEN="$(sed -n 's/.*"refresh_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<<"$RESPONSE")"
if [[ -z "$NEW_TOKEN" ]]; then
  # Le risposte di errore di MAL non contengono token: si possono mostrare.
  die "MyAnimeList non ha restituito un nuovo token (risposta: $RESPONSE). $CONFIG non è stato modificato.
  Se il token è già scaduto, rigeneralo con: bash $SCRIPT_DIR/mal-token.sh IL_TUO_CLIENT_ID"
fi

# Sostituisce solo la riga "token:" del blocco "mal:" (il resto del file resta com'è).
cp "$CONFIG" "$CONFIG.bak"
if ! awk -v tok="$NEW_TOKEN" '
  function lead(s) { match(s, /^ */); return substr(s, 1, RLENGTH) }
  {
    line = $0
    if (inmal && line !~ /^[[:space:]]*$/ && line !~ /^[[:space:]]*#/ && length(lead(line)) <= length(malpre)) inmal = 0
    if (!inmal && !seen && line ~ /^[[:space:]]*mal:[[:space:]]*$/) { inmal = 1; seen = 1; malpre = lead(line); print; next }
    if (inmal && !tok_done && line ~ /^[[:space:]]*token:/) { print lead(line) "token: \"" tok "\""; tok_done = 1; next }
    print
  }
  END { if (!tok_done) exit 2 }' "$CONFIG.bak" > "$CONFIG.tmp"; then
  rm -f "$CONFIG.tmp"
  die "non ho trovato la riga 'token:' sotto 'mal:' in $CONFIG. Il file non è stato modificato."
fi
cat "$CONFIG.tmp" > "$CONFIG"   # mantiene proprietario e permessi del file originale
rm -f "$CONFIG.tmp"

log "Token MAL rinnovato in $CONFIG (valido un mese da adesso; copia precedente in $CONFIG.bak)."
