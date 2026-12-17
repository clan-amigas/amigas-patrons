# Read-only check of the Discord server (2026-12-17): is Patreon's bot on the server, and is its role above the supporter roles?
# Prints the roles from top to bottom and the bots on the server. People are only counted, never named (this log is public).
$ErrorActionPreference = 'Stop'
$cfg = Get-Content -LiteralPath 'config.json' -Raw -Encoding UTF8 | ConvertFrom-Json
$api = 'https://discord.com/api/v10'
$headers = @{ Authorization = "Bot $($env:DISCORD_BOT_TOKEN)"; 'User-Agent' = 'AMIGAS-patrons (github actions, 1.0)' }
$roles = @(Invoke-RestMethod -Uri "$api/guilds/$($cfg.guildId)/roles" -Headers $headers | ForEach-Object { $_ })
$members = @(Invoke-RestMethod -Uri "$api/guilds/$($cfg.guildId)/members?limit=1000" -Headers $headers | ForEach-Object { $_ })
$name = @{}; foreach ($r in $roles) { $name[[string]$r.id] = [string]$r.name }

'--- roles, top to bottom (position) ---'
foreach ($r in ($roles | Sort-Object { [int]$_.position } -Descending)) {
    $kind = if ($r.tags -and $r.tags.bot_id) { "  [bot role: $($r.tags.bot_id)]" } elseif ($r.tags -and $r.tags.integration_id) { '  [integration role]' } else { '' }
    "$([int]$r.position)  $($r.name)$kind"
}
'--- bots on the server ---'
foreach ($m in ($members | Where-Object { $_.user.bot })) {
    $rn = (@($m.roles) | ForEach-Object { $name[[string]$_] }) -join ', '
    "$($m.user.username) (id $($m.user.id))  roles: $rn"
}
$people = @($members | Where-Object { -not $_.user.bot })
"--- people: $($people.Count) ---"
foreach ($r in ($roles | Where-Object { $_.name -match 'サポーター' })) {
    $n = @($people | Where-Object { @($_.roles) -contains [string]$r.id }).Count
    "$($r.name): $n"
}
