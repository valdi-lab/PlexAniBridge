# AniBridge su Raspberry Pi 5: Plex → MyAnimeList

Ogni episodio anime che finisci su Plex (da telefono, TV o web) aggiorna la tua lista MAL.
I metadati di Plex restano quelli di sempre (agente Plex Series, ordinamento TMDB).

File del repository:

| File | A cosa serve |
|---|---|
| [`compose.yaml`](compose.yaml) | avvia AniBridge con Docker sul Pi (dopo il `git clone` è già in `~/PlexAniBridge/`) |
| [`config.yaml`](config.yaml) | **modello** di configurazione: sul Pi lo copi in `~/PlexAniBridge/data/config.yaml` e compili quella copia |
| [`mal-token.sh`](mal-token.sh) | si lancia sul Pi (anche via SSH): crea il token MAL e lo scrive da solo in `data/config.yaml` |
| [`mal-token.ps1`](mal-token.ps1) | alternativa per il PC Windows: crea il token MAL e lo copia negli appunti |
| [`mal-refresh.sh`](mal-refresh.sh) | rinnova da solo il token MAL in `data/config.yaml`; si programma con cron ogni settimana |
| [`.gitignore`](.gitignore) | esclude `data/` (token, database, backup di AniBridge) dal repository |

---

## 1. Backup della lista MAL
Prima di tutto: [myanimelist.net/panel.php?go=export](https://myanimelist.net/panel.php?go=export) → Export anime list.
Se qualcosa va storto, da lì puoi reimportarla. (Anche AniBridge salva copie della lista, ma una tua in più non guasta.)

## 2. Prepara il Pi
Via SSH sul Pi:

```bash
uname -m                 # deve rispondere aarch64 (sistema a 64 bit)
docker compose version   # deve rispondere con una versione

git clone https://github.com/valdi-lab/PlexAniBridge ~/PlexAniBridge
mkdir -p ~/PlexAniBridge/data
cp ~/PlexAniBridge/config.yaml ~/PlexAniBridge/data/config.yaml

# utente e gruppo con cui gira AniBridge (scritti in .env, escluso da git)
printf 'PUID=%s\nPGID=%s\n' "$(id -u)" "$(id -g)" > ~/PlexAniBridge/.env
cat ~/PlexAniBridge/.env
```

Se Docker non c'è: guida ufficiale per Ubuntu [docs.docker.com/engine/install/ubuntu](https://docs.docker.com/engine/install/ubuntu/)
(vale per Ubuntu 24.04 su Raspberry Pi, architettura arm64). Se manca git: `sudo apt install git`.
Se il repository è privato, il Pi deve potervi accedere; in alternativa copia i file a mano
(`compose.yaml` in `~/PlexAniBridge/`, `config.yaml` in `~/PlexAniBridge/data/`).

**I token vanno solo in `~/PlexAniBridge/data/config.yaml`.** La cartella `data/` e il file `.env`
sono esclusi da git (`.gitignore`), quindi token, database, backup e impostazioni locali non finiscono mai
nel repository. Per aggiornare i file del repository sul Pi basta `git pull` (`data/` e `.env` non vengono toccati).

## 3. Token Plex
In Plex Web apri un qualsiasi episodio → **⋯ → Get Info (Ottieni info) → View XML**.
Nell'indirizzo della pagina che si apre c'è `X-Plex-Token=...`: copia il valore e incollalo in `data/config.yaml`
al posto di `INCOLLA_QUI_IL_TOKEN_PLEX`.
(Guida ufficiale: [support.plex.tv – Finding an authentication token](https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/))

In `data/config.yaml` metti anche in `sections` il nome esatto della tua libreria anime
(se hai anche una libreria di film anime, aggiungila: `sections: ["Anime", "Film anime"]`).

## 4. Token MyAnimeList
Due strade, scegline una.

**A. Semplice** – Il pulsante *Generate a MAL API token* nella pagina
[anibridge.eliasbenb.dev/providers/list/mal](https://anibridge.eliasbenb.dev/providers/list/mal/).
Usa il client ID del progetto AniBridge e fa passare il codice di autorizzazione dal loro server.
Funziona, ma ti fidi di loro.

**B. Con la tua app MAL (consigliata)** – Nessun server di terzi.
1. Su [myanimelist.net/apiconfig](https://myanimelist.net/apiconfig) → *Create ID*:
   - App Type: **other** (serve un'app senza client secret, perché AniBridge invia solo il client ID)
   - App Redirect URL: `http://localhost/`
   - Homepage URL: quella che vuoi (es. il tuo profilo MAL); uso non commerciale, hobbyist
2. Copia il **Client ID**. Se la pagina mostra anche un **Client Secret**, il tipo di app non va bene
   per AniBridge: ricreala con un altro tipo senza secret, oppure usa la strada A.
3. **Sul Pi** (consigliato), via SSH:
   ```bash
   bash ~/PlexAniBridge/mal-token.sh IL_TUO_CLIENT_ID
   ```
   Lo script stampa un link: aprilo nel browser del PC o del telefono, accedi a MAL e premi *Allow*.
   Il browser finisce su `http://localhost/?code=...` con un errore (è normale): copia l'indirizzo completo,
   incollalo nel terminale e premi Invio. Lo script scrive token e Client ID in `data/config.yaml`
   (tiene la versione precedente in `data/config.yaml.bak`) e ti propone di riavviare AniBridge.

   **Oppure sul PC Windows**, da PowerShell nella cartella del repository:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\mal-token.ps1 -ClientId IL_TUO_CLIENT_ID
   ```
   Si apre MAL, autorizzi, copi (Ctrl+C) l'indirizzo della pagina di ritorno e premi Invio:
   il refresh token finisce negli appunti.
4. Solo se hai usato lo script per Windows: in `data/config.yaml` sul Pi incolla il token al posto di
   `INCOLLA_QUI_IL_REFRESH_TOKEN_MAL` e togli il `#` da `client_id:` mettendo il tuo Client ID.

> ⚠️ **Scadenza**: per MAL un refresh token dura **un mese** dalla creazione, che lo usi o no
> ([documentazione MAL](https://myanimelist.net/apiconfig/references/authorization)). AniBridge lo rinnova
> mentre gira, ma il token nuovo resta solo in memoria: a ogni avvio rilegge quello di `data/config.yaml`.
> Se quel token ha più di un mese, al primo riavvio (anche del Pi, o per un aggiornamento) nei log compare
> `MAL token refresh failed` e MAL non si aggiorna più. Per evitarlo attiva il rinnovo automatico qui sotto.
> Se è già successo: `bash ~/PlexAniBridge/mal-token.sh IL_TUO_CLIENT_ID` crea un token nuovo e riavvia AniBridge.

### Rinnovo automatico del token MAL
[`mal-refresh.sh`](mal-refresh.sh) chiede a MAL un token nuovo usando quello attuale e lo scrive in
`data/config.yaml` (la versione precedente resta in `data/config.yaml.bak`). Non servono browser né riavvio:
AniBridge legge il file solo all'avvio, e il token vecchio resta valido fino alla sua scadenza.

Provalo una volta a mano:
```bash
bash ~/PlexAniBridge/mal-refresh.sh
```
Deve rispondere `Token MAL rinnovato in ...`. Poi programmalo con cron, con il tuo utente (non con `sudo`),
ogni lunedì alle 4:17:
```bash
( crontab -l 2>/dev/null | grep -v mal-refresh.sh
  echo '17 4 * * 1 bash "$HOME/PlexAniBridge/mal-refresh.sh" >> "$HOME/PlexAniBridge/data/mal-refresh.log" 2>&1' ) | crontab -
crontab -l
```
`crontab -l` deve mostrare la riga con `mal-refresh.sh`. Puoi rilanciare il blocco quante volte vuoi: la riga
non viene duplicata. L'esito dei rinnovi finisce in `data/mal-refresh.log` (`tail ~/PlexAniBridge/data/mal-refresh.log`).
Se lì compare un errore e il token è ormai scaduto, rigeneralo con `mal-token.sh`.

## 5. Primo avvio in prova (dry run)
`data/config.yaml` (copiato dal modello) parte con `dry_run: true`: AniBridge **non modifica MAL**,
scrive solo cosa farebbe.

```bash
cd ~/PlexAniBridge
docker compose up -d
docker compose logs -f
```

L'interfaccia web è su `http://IP-DEL-PI:4848` (pagina *Timeline* per vedere cosa ha abbinato).

Controlla nei log/Timeline almeno queste serie:
- una con **una sola stagione**;
- una con **più stagioni**;
- una che su MAL è **divisa in più voci** (es. due "cour") mentre su TMDB è una stagione unica.

Se una serie risulta "not found" o abbinata male: o manca negli abbinamenti della comunità
(si possono aggiungere [abbinamenti personalizzati](https://anibridge.eliasbenb.dev/mappings/custom-mappings/)),
o quella serie in Plex ha un ordinamento episodi diverso da TMDB (Modifica → Avanzate).

## 6. Attivazione
Quando i risultati ti convincono: in `data/config.yaml` metti `dry_run: false`, poi

```bash
docker compose restart
```

> ⚠️ **Il primo giro vero recupera tutto lo storico**: con `periodic` attivo, AniBridge porta su MAL
> **tutto ciò che risulta visto** nella libreria anime di Plex (anche anni fa): può creare voci nuove,
> alzare gli episodi visti e impostare date. È proprio quello che il dry run ti mostra: guardalo con attenzione.
> Con `prevent_regressions` non abbassa mai episodi visti, stato o date già presenti su MAL;
> con `destructive_sync: false` non cancella nulla.
>
> Se invece vuoi solo il comportamento "alla MAL-Sync" (aggiorna quando guardi, d'ora in poi), puoi provare
> `scan_modes: [webhook]`. Non è verificato che un webhook aggiorni solo la serie appena vista: controllalo
> prima in dry run.

## 7. Webhook Plex (aggiornamento istantaneo)
Plex Web → **Impostazioni → (account) Webhooks → Aggiungi webhook**:

```
http://localhost:4848/webhook/plex
```

`localhost` va bene perché Plex e AniBridge girano sullo stesso Pi e AniBridge usa la rete dell'host.
**Eccezione:** se Plex gira in Docker con rete *bridge* (non `host`), usa invece `http://IP-DEL-PI:4848/webhook/plex`
e in `data/config.yaml` metti `url: "http://IP-DEL-PI:32400"`.

Se i webhook non arrivano, controlla che in Impostazioni server → Rete l'opzione Webhooks sia attiva.

## 8. Prova finale
Guarda un episodio dal **telefono** fino alla fine → entro pochi secondi deve comparire nei log
e su MAL. Se il webhook dovesse perdere un evento, il giro completo ogni 24 h lo recupera.

---

### Comandi utili
```bash
cd ~/PlexAniBridge
docker compose logs -f            # log in diretta
docker compose restart            # dopo aver modificato data/config.yaml
docker compose pull && docker compose up -d   # aggiornare AniBridge
git pull                          # aggiornare i file di questo repository (data/ non viene toccata)
tail data/mal-refresh.log         # esito dei rinnovi automatici del token MAL
```

Documentazione: [anibridge.eliasbenb.dev](https://anibridge.eliasbenb.dev/)
