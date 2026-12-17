# Keeps Magpie's saved data (WTF\Account\<account>\SavedVariables\Magpie.lua)
# the same on every PC you play from, through a cloud folder such as
# OneDrive or Dropbox. "Set up sync.bat" picks the folder; "Update prices.bat"
# runs this each time it runs.
#
# It only copies the file as a whole, newest copy wins. It never opens or
# reads what is inside, and it does nothing while the game is running, since
# the game writes the file when you log out.
param(
    [Parameter(Mandatory = $true)][string]$AddonDir,
    # First run on a PC: a copy already in the cloud folder wins over this PC's.
    [switch]$PreferCloud
)

$ErrorActionPreference = 'Stop'
$AddonDir = (Resolve-Path -LiteralPath $AddonDir).Path
$setting = Join-Path $AddonDir 'Sync folder.txt'
if (-not (Test-Path -LiteralPath $setting)) { exit 0 }
$cloudRoot = (Get-Content -LiteralPath $setting -TotalCount 1)
if ($cloudRoot) { $cloudRoot = $cloudRoot.Trim().Trim('"') }
if (-not $cloudRoot -or -not (Test-Path -LiteralPath $cloudRoot -PathType Container)) {
    Write-Output "Sync: the folder in 'Sync folder.txt' was not found, so nothing was synced."
    exit 0
}

# Interface\AddOns\Magpie -> the game folder that holds WTF.
$gameDir = Split-Path (Split-Path (Split-Path $AddonDir -Parent) -Parent) -Parent
$accountsDir = Join-Path (Join-Path $gameDir 'WTF') 'Account'
if (-not (Test-Path -LiteralPath $accountsDir -PathType Container)) {
    Write-Output "Sync: no WTF\Account folder found next to the game yet. Log in once first."
    exit 0
}

# The game writes the file when you log out, so never sync while it runs.
$running = Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ProcessName -like 'wow*' -or ($_.Path -and $_.Path.StartsWith($gameDir, [StringComparison]::OrdinalIgnoreCase))
}
if ($running) {
    Write-Output "Sync: the game is running, so Magpie's data was left alone. It syncs on the next update after you quit."
    exit 0
}

$cloudDir = Join-Path $cloudRoot 'Magpie sync'

# Copies through a temporary name, then keeps the source's time, so the two
# copies compare as equal afterwards.
function Copy-Whole([string]$from, [string]$to) {
    $folder = Split-Path $to -Parent
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $temp = "$to.syncing"
    Copy-Item -LiteralPath $from -Destination $temp -Force
    Move-Item -LiteralPath $temp -Destination $to -Force
    (Get-Item -LiteralPath $to).LastWriteTimeUtc = (Get-Item -LiteralPath $from).LastWriteTimeUtc
}

foreach ($account in Get-ChildItem -LiteralPath $accountsDir -Directory) {
    if ($account.Name -eq 'SavedVariables') { continue }
    $local = Join-Path (Join-Path $account.FullName 'SavedVariables') 'Magpie.lua'
    $remote = Join-Path (Join-Path $cloudDir $account.Name) 'Magpie.lua'
    $hasLocal = Test-Path -LiteralPath $local -PathType Leaf
    $hasRemote = Test-Path -LiteralPath $remote -PathType Leaf
    if (-not $hasLocal -and -not $hasRemote) { continue }

    $direction = $null
    if ($hasLocal -and -not $hasRemote) { $direction = 'up' }
    elseif ($hasRemote -and -not $hasLocal) { $direction = 'down' }
    elseif ($PreferCloud) { $direction = 'down' }
    else {
        $localTime = (Get-Item -LiteralPath $local).LastWriteTimeUtc
        $remoteTime = (Get-Item -LiteralPath $remote).LastWriteTimeUtc
        $seconds = ($localTime - $remoteTime).TotalSeconds
        if ($seconds -gt 2) { $direction = 'up' }
        elseif ($seconds -lt -2) { $direction = 'down' }
    }

    try {
        if ($direction -eq 'up') {
            Copy-Whole $local $remote
            Write-Output "Sync: $($account.Name) - this PC's Magpie data copied to the cloud folder."
        } elseif ($direction -eq 'down') {
            # Keep this PC's copy beside it, in case it held something newer.
            if ($hasLocal) { Copy-Item -LiteralPath $local -Destination "$local.before-sync" -Force }
            Copy-Whole $remote $local
            Write-Output "Sync: $($account.Name) - Magpie data taken from the cloud folder."
        }
    } catch {
        Write-Output "Sync: $($account.Name) - could not copy ($($_.Exception.Message)). Nothing was lost."
    }
}
exit 0
