param([string]$MockDir = '', [string]$Out = 'patrons.txt', [string]$Config = 'config.json')
# AMIGAS supporters' list, rebuilt automatically (2026-12-15).
# Who is a supporter: the Discord roles that Patreon's own Discord integration gives for each tier.
# Their VRChat display name: the newest message each of them wrote in the name channel of the Discord server.
# Output: patrons.txt  ("AMIGAS-PATRONS 1", then D|name  G|name  S|name), read by the VRChat worlds.
# Runs on GitHub Actions (pwsh) with the secret DISCORD_BOT_TOKEN. -MockDir <folder> reads members.json and
# messages.json from a folder instead of Discord (for testing). Nothing is written when Discord cannot be read.
$ErrorActionPreference = 'Stop'
$cfg = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
$api = 'https://discord.com/api/v10'
if (-not $MockDir -and [string]$cfg.guildId -eq '0') { 'not set up yet (config.json): nothing done'; return }

function Get-Discord([string]$path) {
    $headers = @{ Authorization = "Bot $($env:DISCORD_BOT_TOKEN)"; 'User-Agent' = 'AMIGAS-patrons (github actions, 1.0)' }
    for ($try = 0; $try -lt 5; $try++) {
        try { return Invoke-RestMethod -Uri "$api$path" -Headers $headers -Method Get }
        catch {
            $code = 0; if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
            if ($code -eq 429) { Start-Sleep -Seconds 3; continue }   # rate limited: wait and try again
            throw "Discord $path failed ($code)"
        }
    }
    throw "Discord $path failed (rate limited)"
}

# ---- members and their roles ----
if ($MockDir) { $members = @(Get-Content -LiteralPath (Join-Path $MockDir 'members.json') -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) }
else {
    if (-not $env:DISCORD_BOT_TOKEN) { throw 'DISCORD_BOT_TOKEN is not set' }
    $members = @(); $after = '0'
    while ($true) {
        $page = @(Get-Discord "/guilds/$($cfg.guildId)/members?limit=1000&after=$after" | ForEach-Object { $_ })
        $members += $page
        if ($page.Count -lt 1000) { break }
        $after = $page[-1].user.id
    }
}
if ($members.Count -eq 0) { throw 'no members read: check the bot and the server ID' }

# ---- the supporter roles: IDs in config.json "roles", and/or role names in "roleNames" looked up on the server ----
$tiers = @(@(3, 'diamond'), @(2, 'gold'), @(1, 'silver'))
$tierIds = @{}
foreach ($p in $tiers) { $tierIds[$p[0]] = @(@($cfg.roles.($p[1])) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
if ($cfg.roleNames) {
    if ($MockDir) {
        $rp = Join-Path $MockDir 'roles.json'
        $serverRoles = if (Test-Path -LiteralPath $rp) { @(Get-Content -LiteralPath $rp -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) } else { @() }
    } else { $serverRoles = @(Get-Discord "/guilds/$($cfg.guildId)/roles" | ForEach-Object { $_ }) }
    foreach ($p in $tiers) {
        $want = @(@($cfg.roleNames.($p[1])) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        foreach ($sr in $serverRoles) { if ($want -ccontains [string]$sr.name) { $tierIds[$p[0]] += [string]$sr.id } }
    }
}
if (($tierIds[3].Count + $tierIds[2].Count + $tierIds[1].Count) -eq 0) { throw 'no supporter roles found: check config.json' }

$tierOf = @{}   # user id -> 3 diamond, 2 gold, 1 silver
foreach ($m in $members) {
    $t = 0
    foreach ($r in @($m.roles)) {
        $r = [string]$r
        if ($tierIds[3] -contains $r) { $t = [Math]::Max($t, 3) }
        elseif ($tierIds[2] -contains $r) { $t = [Math]::Max($t, 2) }
        elseif ($tierIds[1] -contains $r) { $t = [Math]::Max($t, 1) }
    }
    if ($t -gt 0) { $tierOf[[string]$m.user.id] = $t }
}

# ---- VRChat names from the name channel (newest message of each person wins) ----
if ($MockDir) { $messages = @(Get-Content -LiteralPath (Join-Path $MockDir 'messages.json') -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) }
else {
    $messages = @(); $before = ''
    for ($n = 0; $n -lt 50; $n++) {   # up to 5,000 messages
        $q = "/channels/$($cfg.nameChannelId)/messages?limit=100"; if ($before) { $q += "&before=$before" }
        $page = @(Get-Discord $q | ForEach-Object { $_ })
        $messages += $page
        if ($page.Count -lt 100) { break }
        $before = $page[-1].id
    }
}

function Clean([string]$s) {
    if ($null -eq $s) { return '' }
    $line = ($s -split "`n")[0].Trim()
    $line = $line -replace '[\x00-\x1F]', ''   # control characters
    $line = $line.Trim('`', ' ', [char]0x3000)
    if ($line.Length -gt 40) { return '' }      # the worlds ignore longer names
    return $line
}

$nameOf = @{}
foreach ($msg in ($messages | Sort-Object { [decimal]$_.id } -Descending)) {   # newest first
    if ($msg.author.bot -or $msg.pinned) { continue }   # bots and the pinned instructions are not names
    $id = [string]$msg.author.id
    if ($nameOf.ContainsKey($id)) { continue }
    $name = Clean $msg.content
    if ($name) { $nameOf[$id] = $name }
}

# ---- the list ----
$letter = @{ 3 = 'D'; 2 = 'G'; 1 = 'S' }
$rows = foreach ($id in $tierOf.Keys) {
    if ($nameOf.ContainsKey($id)) { [pscustomobject]@{ tier = $tierOf[$id]; name = $nameOf[$id] } }
}
$seen = @{}
$lines = @('AMIGAS-PATRONS 1', '# Automatic. D diamond, G gold, S silver. VRChat display names from the AMIGAS Discord (Patreon roles).')
foreach ($r in ($rows | Sort-Object @{ Expression = 'tier'; Descending = $true }, @{ Expression = { $_.name.ToLowerInvariant() } })) {
    if ($seen.ContainsKey($r.name)) { continue }   # one line per name (the highest tier comes first)
    $seen[$r.name] = 1
    $lines += "$($letter[$r.tier])|$($r.name)"
}
$text = ($lines -join "`n") + "`n"

$Out = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $Out))
$old = if (Test-Path -LiteralPath $Out) { [IO.File]::ReadAllText($Out, [Text.Encoding]::UTF8) } else { '' }
"members $($members.Count), supporters with a tier role $($tierOf.Count), names given $($nameOf.Count), listed $($lines.Count - 2)"
if ($old -ceq $text) { 'no change'; return }
[IO.File]::WriteAllText($Out, $text, (New-Object Text.UTF8Encoding($false)))
'list updated'
