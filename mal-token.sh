#!/usr/bin/env bash
# Genera un refresh token MyAnimeList con la TUA app MAL e lo scrive in data/config.yaml.
# Si lancia direttamente sul Pi, anche via SSH: il browser lo usi su PC o telefono.
# Flusso ufficiale: https://myanimelist.net/apiconfig/references/authorization (OAuth2 + PKCE "plain")
#
# Prerequisito: app creata su https://myanimelist.net/apiconfig con
#   - App Type: other   (nessun client secret: AniBridge invia solo il client_id)
#   - App Redirect URL: http://localhost/
#
# Uso:  bash ~/PlexAniBridge/mal-token.sh IL_TUO_CLIENT_ID
# Il token scade dopo un mese: per tenerlo sempre fresco c'e' mal-refresh.sh (da cron, vedi README.md).
# Se e' gia' scaduto, basta rilanciare questo script.

set -euo pipefail

CLIENT_ID="${1:-}"
REDIRECT_URI="http://localhost/"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${CONFIG:-$SCRIPT_DIR/data/config.yaml}"

die() { echo "Errore: $*" >&2; exit 1; }
urldecode() { local s="${1//+/ }"; printf '%b' "${s//%/\\x}"; }
random_string() { head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9._~-' | cut -c "1-$1"; }

command -v curl >/dev/null || die "manca curl (sudo apt install curl)."
[[ -f "$CONFIG" ]] || die "non trovo $CONFIG. Crealo prima dal modello:
  mkdir -p \"$SCRIPT_DIR/data\" && cp \"$SCRIPT_DIR/config.yaml\" \"$CONFIG\""

if [[ -z "$CLIENT_ID" ]]; then
  read -r -p "Client ID della tua app MAL: " CLIENT_ID
fi
[[ "$CLIENT_ID" =~ ^[A-Za-z0-9]+$ ]] || die "Client ID non valido."

# code_verifier PKCE (43-128 caratteri; con "plain" la challenge coincide) e state anti-manomissione
VERIFIER="$(random_string 64)"
STATE="$(random_string 32 | tr -dc 'A-Za-z0-9')"
(( ${#VERIFIER} >= 43 )) || die "generazione del code_verifier non riuscita, riprova."

AUTH_URL="https://myanimelist.net/v1/oauth2/authorize?response_type=code&client_id=${CLIENT_ID}&state=${STATE}&redirect_uri=http%3A%2F%2Flocalhost%2F&code_challenge=${VERIFIER}&code_challenge_method=plain"

cat <<EOF

1) Apri questo indirizzo nel browser di un qualsiasi dispositivo (PC o telefono),
   accedi a MyAnimeList e premi "Allow":

$AUTH_URL

2) Il browser finira' su http://localhost/?code=... e mostrera' un errore: e' normale.
3) Copia l'indirizzo COMPLETO dalla barra del browser, incollalo qui sotto e premi Invio.

EOF
# Su un Ubuntu con interfaccia grafica apre direttamente il browser
if [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] && command -v xdg-open >/dev/null; then
  xdg-open "$AUTH_URL" >/dev/null 2>&1 || true
fi
read -r -p "Indirizzo completo: " REDIRECTED
REDIRECTED="${REDIRECTED//[$'\r\n\t ']/}"

CODE_ENC="$(sed -n 's/.*[?&]code=\([^&#]*\).*/\1/p' <<<"$REDIRECTED")"
STATE_ENC="$(sed -n 's/.*[?&]state=\([^&#]*\).*/\1/p' <<<"$REDIRECTED")"
[[ -n "$CODE_ENC" ]] || die "nell'indirizzo non c'e' il parametro 'code'. Riprova."
[[ "$(urldecode "$STATE_ENC")" == "$STATE" ]] || die "il parametro 'state' non corrisponde (indirizzo sbagliato o di un tentativo precedente). Riprova."
CODE="$(urldecode "$CODE_ENC")"

RESPONSE="$(curl -sS -X POST "https://myanimelist.net/v1/oauth2/token" \
  --data-urlencode "client_id=${CLIENT_ID}" \
  --data-urlencode "grant_type=authorization_code" \
  --data-urlencode "code=${CODE}" \
  --data-urlencode "code_verifier=${VERIFIER}" \
  --data-urlencode "redirect_uri=${REDIRECT_URI}")" || die "richiesta a MyAnimeList non riuscita."

REFRESH_TOKEN="$(sed -n 's/.*"refresh_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<<"$RESPONSE")"
[[ -n "$REFRESH_TOKEN" ]] || die "MyAnimeList non ha restituito un refresh token. Risposta: $RESPONSE"

# Scrive token e client_id nel blocco "mal:" di config.yaml (il blocco "plex:" non viene toccato).
cp "$CONFIG" "$CONFIG.bak"
if ! awk -v tok="$REFRESH_TOKEN" -v cid="$CLIENT_ID" '
  function lead(s) { match(s, /^ */); return substr(s, 1, RLENGTH) }
  function add_cid() { if (!cid_done) { print malpre "  client_id: \"" cid "\""; cid_done = 1 } }
  {
    line = $0
    if (inmal && line !~ /^[[:space:]]*$/ && line !~ /^[[:space:]]*#/ && length(lead(line)) <= length(malpre)) {
      add_cid(); inmal = 0
    }
    if (!inmal && !seen && line ~ /^[[:space:]]*mal:[[:space:]]*$/) { inmal = 1; seen = 1; malpre = lead(line); print; next }
    if (inmal && line ~ /^[[:space:]]*token:/) { print lead(line) "token: \"" tok "\""; tok_done = 1; next }
    if (inmal && line ~ /^[[:space:]]*#?[[:space:]]*client_id:/) { print lead(line) "client_id: \"" cid "\""; cid_done = 1; next }
    print
  }
  END {
    if (inmal) add_cid()
    if (!tok_done) exit 2
  }' "$CONFIG.bak" > "$CONFIG.tmp"; then
  rm -f "$CONFIG.tmp"
  die "non ho trovato la riga 'token:' sotto 'mal:' in $CONFIG. Il file non e' stato modificato."
fi
cat "$CONFIG.tmp" > "$CONFIG"   # mantiene proprietario e permessi del file originale
rm -f "$CONFIG.tmp"

echo
echo "Fatto: refresh token e client_id scritti in $CONFIG (non li stampo a schermo)."
echo "Copia della versione precedente: $CONFIG.bak"

if command -v docker >/dev/null && [[ -f "$SCRIPT_DIR/compose.yaml" ]]; then
  read -r -p "Riavvio AniBridge adesso per usare il nuovo token? [s/N] " ANSWER
  if [[ "$ANSWER" =~ ^[sSyY]$ ]]; then
    if ! (cd "$SCRIPT_DIR" && docker compose restart); then
      echo "Riavvio non riuscito: lancia tu 'docker compose restart' in $SCRIPT_DIR (se serve, con sudo)."
    fi
  fi
fi
