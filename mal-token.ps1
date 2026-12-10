<#
  Genera un refresh token MyAnimeList con la TUA app MAL, senza passare da server di terzi.
  Flusso ufficiale: https://myanimelist.net/apiconfig/references/authorization (OAuth2 + PKCE "plain").

  Prerequisito: app creata su https://myanimelist.net/apiconfig con
    - App Type: other   (nessun client secret: AniBridge invia solo il client_id)
    - App Redirect URL: http://localhost/

  Uso (da PowerShell, nella cartella del repository):
    powershell -ExecutionPolicy Bypass -File .\mal-token.ps1 -ClientId IL_TUO_CLIENT_ID
#>
param(
    [Parameter(Mandatory = $true)][string]$ClientId,
    [string]$RedirectUri = "http://localhost/"
)

$ErrorActionPreference = "Stop"

# code_verifier PKCE: 64 caratteri casuali tra quelli ammessi (con "plain" la challenge coincide)
$alphabet = [char[]]"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
$bytes = New-Object byte[] 64
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$verifier = -join ($bytes | ForEach-Object { $alphabet[$_ % $alphabet.Length] })
$state = [guid]::NewGuid().ToString("N")

$authorizeUrl = "https://myanimelist.net/v1/oauth2/authorize" +
    "?response_type=code" +
    "&client_id=" + [uri]::EscapeDataString($ClientId) +
    "&state=" + $state +
    "&redirect_uri=" + [uri]::EscapeDataString($RedirectUri) +
    "&code_challenge=" + $verifier +
    "&code_challenge_method=plain"

Write-Host ""
Write-Host "1) Si apre il browser su MyAnimeList: accedi e premi 'Allow'."
Write-Host "2) Arriverai su una pagina che non si carica (http://localhost/?code=...): e' normale."
Write-Host "3) Copia (Ctrl+C) l'indirizzo COMPLETO dalla barra del browser, poi torna qui e premi Invio."
Write-Host "   (L'indirizzo e' lungo oltre 1000 caratteri: lo leggo dagli appunti, non serve incollarlo.)"
Write-Host ""
Start-Process $authorizeUrl

[void](Read-Host "Premi Invio dopo aver copiato l'indirizzo")
$redirected = (Get-Clipboard -Raw).Trim()

$codeMatch = [regex]::Match($redirected, "[?&]code=([^&#]+)")
$stateMatch = [regex]::Match($redirected, "[?&]state=([^&#]+)")
if (-not $codeMatch.Success) { throw "Nell'indirizzo non c'e' il parametro 'code'. Riprova." }
if (-not $stateMatch.Success -or [uri]::UnescapeDataString($stateMatch.Groups[1].Value) -ne $state) {
    throw "Il parametro 'state' non corrisponde: indirizzo sbagliato o di un tentativo precedente. Riprova."
}
$code = [uri]::UnescapeDataString($codeMatch.Groups[1].Value)

$body = @{
    client_id     = $ClientId
    grant_type    = "authorization_code"
    code          = $code
    code_verifier = $verifier
    redirect_uri  = $RedirectUri
}
$response = Invoke-RestMethod -Method Post -Uri "https://myanimelist.net/v1/oauth2/token" `
    -Body $body -ContentType "application/x-www-form-urlencoded"

if (-not $response.refresh_token) { throw "MAL non ha restituito un refresh token." }

Set-Clipboard -Value $response.refresh_token
Write-Host ""
Write-Host "Fatto: il refresh token e' negli appunti (non lo stampo a schermo)."
Write-Host "Incollalo in data/config.yaml sul Pi al posto di INCOLLA_QUI_IL_REFRESH_TOKEN_MAL"
Write-Host "e aggiungi anche   client_id: `"$ClientId`"   sotto mal:"
Write-Host "Scade dopo circa un mese (vedi README.md)."
