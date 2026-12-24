#requires -Version 5.1
<#
    SCOOP MANAGER 3.5
    Interfaccia TUI per Scoop - PowerShell puro
    Compatibile con Windows PowerShell 5.1 e PowerShell 7+
#>

$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'Scoop Manager 3.5'

# Individua Scoop e la sua directory principale
$ScoopCommand = Get-Command scoop -ErrorAction SilentlyContinue
if (-not $ScoopCommand) {
    Write-Host "`nScoop non è stato trovato nel PATH." -ForegroundColor Red
    Write-Host "Apri PowerShell dove il comando 'scoop' funziona e riprova."
    Read-Host "Premi INVIO per uscire"
    return
}

if ($env:SCOOP) {
    $script:ScoopRoot = $env:SCOOP
} else {
    $scoopCommandPath = $ScoopCommand.Source
    if ($scoopCommandPath -and $scoopCommandPath -match '[\/]shims[\/]scoop\.(ps1|cmd)$') {
        $script:ScoopRoot = Split-Path -Parent (Split-Path -Parent $scoopCommandPath)
    } else {
        $script:ScoopRoot = Join-Path $HOME 'scoop'
    }
}

# Imposta la dimensione iniziale solo al primo avvio (poi resta ridimensionabile)
try {
    $rawUI = $Host.UI.RawUI
    $startupWidth = 77
    $startupHeight = 44

    $buffer = $rawUI.BufferSize
    if ($buffer.Width -lt $startupWidth) {
        $buffer.Width = $startupWidth
        $rawUI.BufferSize = $buffer
    }

    $window = $rawUI.WindowSize
    if ($window.Width -lt $startupWidth) {
        $window.Width = $startupWidth
    }
    if ($window.Height -lt $startupHeight) {
        $window.Height = $startupHeight
    }
    $rawUI.WindowSize = $window
} catch { }

# Stato globale e cache in memoria
$script:LastStatus = @()
$script:LastStatusTime = $null
$script:LastStatusCount = $null
$script:UpdateApps = @()
$script:HeldApps = @()
$script:HeldAppsAvailable = $false
$script:CachedInstalledApps = $null
$script:CachedHeldApps = $null

# Sequenze ANSI
$script:Esc = [char]27
$script:AnsiReset = "$($script:Esc)[0m"
$script:AnsiOrange = "$($script:Esc)[38;2;255;140;0m"

# Box-drawing marcato (con fallback ASCII se necessario)
$script:SupportsBoxDrawing = ($Host.UI.RawUI.OutputEncoding.EncodingName -notmatch 'ASCII')
if ($script:SupportsBoxDrawing) {
    $script:Box = @{
        TL2 = [string][char]0x2554; TR2 = [string][char]0x2557; BL2 = [string][char]0x255A; BR2 = [string][char]0x255D
        H2  = [string][char]0x2550; V2  = [string][char]0x2551; ML2 = [string][char]0x2560; MR2 = [string][char]0x2563
        TL  = [string][char]0x250C; TR  = [string][char]0x2510; BL  = [string][char]0x2514; BR  = [string][char]0x2518
        H   = [string][char]0x2500; V   = [string][char]0x2502; ML  = [string][char]0x251C; MR  = [string][char]0x2524
    }
} else {
    $script:Box = @{
        TL2 = '+'; TR2 = '+'; BL2 = '+'; BR2 = '+'; H2 = '='; V2 = '|'; ML2 = '+'; MR2 = '+'
        TL  = '+'; TR  = '+'; BL  = '+'; BR  = '+'; H  = '-'; V  = '|'; ML  = '+'; MR  = '+'
    }
}

function Get-UiWidth {
    param(
        [int]$MinWidth = 78,
        [int]$MaxWidth = 120
    )
    try {
        $rawUI = $Host.UI.RawUI
        $winW = [int]$rawUI.WindowSize.Width
        if ($winW -gt 0) {
            $usable = $winW - 2
            if ($usable -lt $MinWidth) { return [Math]::Max(40, $winW - 1) }
            return [Math]::Min($MaxWidth, $usable)
        }
    } catch { }
    return 86
}

function Get-CenterIndent {
    param([int]$ContentWidth = 0)
    if ($ContentWidth -le 0) { $ContentWidth = Get-UiWidth }
    try {
        $winW = $Host.UI.RawUI.WindowSize.Width
        if ($winW -gt ($ContentWidth + 2)) {
            return (' ' * [Math]::Floor(($winW - $ContentWidth) / 2))
        }
    } catch { }
    return ''
}

function Write-BoxTop {
    param([int]$Width = 0, [string]$Title = '', [ConsoleColor]$Color = 'DarkCyan', [bool]$Double = $false)
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $tl = if ($Double) { $script:Box.TL2 } else { $script:Box.TL }
    $tr = if ($Double) { $script:Box.TR2 } else { $script:Box.TR }
    $h  = if ($Double) { $script:Box.H2  } else { $script:Box.H  }
    $inner = [Math]::Max(1, $Width - 2)
    if ($Title) {
        $label = " $Title "
        if ($label.Length -ge $inner) { $label = $label.Substring(0, [Math]::Max(1, $inner - 1)) + ' ' }
        $rem = [Math]::Max(0, $inner - $label.Length)
        $left = [Math]::Floor($rem / 2)
        $right = $rem - $left
        Write-Host ("{0}{1}{2}{3}{4}{5}" -f $indent, $tl, ($h * $left), $label, ($h * $right), $tr) -ForegroundColor $Color
    } else {
        Write-Host ("{0}{1}{2}{3}" -f $indent, $tl, ($h * $inner), $tr) -ForegroundColor $Color
    }
}

function Write-BoxBottom {
    param([int]$Width = 0, [ConsoleColor]$Color = 'DarkCyan', [bool]$Double = $false)
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $bl = if ($Double) { $script:Box.BL2 } else { $script:Box.BL }
    $br = if ($Double) { $script:Box.BR2 } else { $script:Box.BR }
    $h  = if ($Double) { $script:Box.H2  } else { $script:Box.H  }
    Write-Host ("{0}{1}{2}{3}" -f $indent, $bl, ($h * [Math]::Max(1, $Width - 2)), $br) -ForegroundColor $Color
}

function Write-BoxDivider {
    param([int]$Width = 0, [ConsoleColor]$Color = 'DarkGray', [bool]$Double = $false)
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $ml = if ($Double) { $script:Box.ML2 } else { $script:Box.ML }
    $mr = if ($Double) { $script:Box.MR2 } else { $script:Box.MR }
    $h  = if ($Double) { $script:Box.H2  } else { $script:Box.H  }
    Write-Host ("{0}{1}{2}{3}" -f $indent, $ml, ($h * [Math]::Max(1, $Width - 2)), $mr) -ForegroundColor $Color
}

function Write-BoxLine {
    param(
        [string]$Text = '',
        [int]$Width = 0,
        [ConsoleColor]$BorderColor = 'DarkGray',
        [ConsoleColor]$TextColor = 'Gray',
        [bool]$Double = $false
    )
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $v = if ($Double) { $script:Box.V2 } else { $script:Box.V }
    $inner = [Math]::Max(1, $Width - 4)
    $clean = ($Text -replace "`r?`n", ' ')
    if ($clean.Length -gt $inner) {
        $clean = $clean.Substring(0, [Math]::Max(0, $inner - 1)) + '…'
    }
    $line = "{0}{1} {2} {1}" -f $indent, $v, $clean.PadRight($inner)
    Write-Host $line -ForegroundColor $TextColor
}

function Invalidate-ScoopCache {
    $script:CachedInstalledApps = $null
    $script:CachedHeldApps = $null
}

function Read-StyledInput {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Prefix = ''
    )

    if ($Prefix) { Write-Host $Prefix -NoNewline }
    Write-Host ("{0}{1}: {2}" -f $script:AnsiOrange, $Prompt, $script:AnsiReset) -NoNewline

    try {
        $raw = $Host.UI.RawUI
        if ([Console]::IsInputRedirected) { return (Read-Host) }

        $origFg = $raw.ForegroundColor
        $origBg = $raw.BackgroundColor
        $startPos = $raw.CursorPosition
        $buffer = New-Object System.Text.StringBuilder

        try {
            while ($true) {
                $key = $raw.ReadKey('NoEcho,IncludeKeyDown')
                $vk = $key.VirtualKeyCode
                $ch = $key.Character

                if ($vk -eq 13) {
                    break
                } elseif ($vk -eq 8) {
                    if ($buffer.Length -gt 0) {
                        $buffer.Length--
                        $raw.CursorPosition = $startPos
                        $raw.ForegroundColor = [ConsoleColor]::Black
                        $raw.BackgroundColor = [ConsoleColor]::White
                        if ($buffer.Length -gt 0) { [Console]::Write($buffer.ToString()) }
                        $raw.ForegroundColor = $origFg
                        $raw.BackgroundColor = $origBg
                        [Console]::Write(' ')
                        $raw.CursorPosition = [System.Management.Automation.Host.Coordinates]::new(
                            [Math]::Min($raw.BufferSize.Width - 1, $startPos.X + $buffer.Length),
                            $startPos.Y
                        )
                    }
                } elseif ($vk -eq 27) {
                    $clearLen = $buffer.Length
                    $buffer.Clear() | Out-Null
                    $raw.CursorPosition = $startPos
                    $raw.ForegroundColor = $origFg
                    $raw.BackgroundColor = $origBg
                    if ($clearLen -gt 0) { [Console]::Write((' ' * $clearLen)) }
                    $raw.CursorPosition = $startPos
                } elseif ([int]$ch -ge 32) {
                    [void]$buffer.Append($ch)
                    $raw.CursorPosition = $startPos
                    $raw.ForegroundColor = [ConsoleColor]::Black
                    $raw.BackgroundColor = [ConsoleColor]::White
                    [Console]::Write($buffer.ToString())
                    $raw.ForegroundColor = $origFg
                    $raw.BackgroundColor = $origBg
                }
            }
        } finally {
            $raw.ForegroundColor = $origFg
            $raw.BackgroundColor = $origBg
        }

        [Console]::WriteLine()
        return $buffer.ToString()
    } catch {
        return (Read-Host)
    }
}

function Pause-Menu {
    Write-Host ""
    [void](Read-StyledInput -Prompt 'Premi INVIO per tornare al menu')
}

function Show-Header {
    $w = Get-UiWidth
    Clear-Host
    Write-BoxTop -Width $w -Title 'SCOOP MANAGER 3.5' -Color DarkCyan -Double $true
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text '    _____                        __  ___'
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text '   / ___/_________  ____  ____  /  |/  /___  ____  ____  ____  ___  ____'
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text '   \__ \/ ___/ __ \/ __ \/ __ \/ /|_/ / __ \/ __ \/ __ \/ __ \/ _ \/ __/'
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text '  ___/ / /__/ /_/ / /_/ / /_/ / /  / / /_/ / / / / /_/ / /_/ /  __/ /'
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text ' /____/\___/\____/\____/ .___/_/  /_/\__,_/_/ /_/\__,_/\__, /\___/_/'
    Write-BoxLine -Width $w -BorderColor DarkCyan -TextColor Cyan -Double $true -Text '                      /_/                             /____/  TUI'
    Write-BoxBottom -Width $w -Color DarkCyan -Double $true
    Write-Host ""
}

function Show-SectionHeader {
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Description
    )
    $w = Get-UiWidth
    Show-Header
    Write-BoxTop -Width $w -Title $Title.ToUpper() -Color Cyan
    Write-BoxLine -Text $Description -Width $w -BorderColor DarkCyan -TextColor Gray
    Write-BoxBottom -Width $w -Color Cyan
    Write-Host ""
}

function Write-OperationLog {
    param([string]$Message)
    try {
        $logDirectory = Join-Path $PSScriptRoot 'Logs'
        if (-not (Test-Path -LiteralPath $logDirectory)) {
            New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
        }
        $logPath = Join-Path $logDirectory 'ScoopManager.log'
        $entry = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $logPath -Value $entry -Encoding UTF8
    } catch { }
}

function Invoke-ScoopCommand {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $commandText = 'scoop ' + ($Arguments -join ' ')
    Write-OperationLog "COMMAND | $commandText"
    $global:LASTEXITCODE = 0
    $output = @(& scoop @Arguments 2>&1 | ForEach-Object { "$_" })
    $pipelineOk = $?
    $exitCode = $LASTEXITCODE
    Write-OperationLog "RESULT  | ExitCode=$exitCode | $commandText"

    if ($Arguments.Count -gt 0 -and $Arguments[0] -in @('install','uninstall','update','hold','unhold','reset','import','bucket','cleanup')) {
        Invalidate-ScoopCache
    }

    return [PSCustomObject]@{
        Arguments = $Arguments
        Command   = $commandText
        Output    = @($output)
        ExitCode  = $exitCode
        Success   = ($pipelineOk -and ($exitCode -eq 0))
    }
}

function Show-CommandPreview {
    param([string]$Command)
    $w = Get-UiWidth
    Write-Host ''
    Write-BoxTop -Width $w -Title 'COMANDO DA ESEGUIRE' -Color DarkCyan
    Write-BoxLine -Text $Command -Width $w -BorderColor DarkCyan -TextColor White
    Write-BoxBottom -Width $w -Color DarkCyan
    Write-Host ''
}

function Get-AppVersion {
    param([Parameter(Mandatory = $true)][string]$AppPath)
    try {
        $currentLink = Join-Path $AppPath 'current'
        if (Test-Path -LiteralPath $currentLink) {
            $item = Get-Item -LiteralPath $currentLink -Force -ErrorAction SilentlyContinue
            if ($item.Target) {
                $targetLeaf = Split-Path -Leaf ([string](@($item.Target)[0]))
                if ($targetLeaf) { return $targetLeaf }
            }
        }
        $versionDirectory = Get-ChildItem -LiteralPath $AppPath -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'current' } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($versionDirectory) { return $versionDirectory.Name }
    } catch { }
    return '—'
}

function Get-AppLastUpdated {
    param([Parameter(Mandatory = $true)][string]$AppPath)
    try {
        $currentLink = Join-Path $AppPath 'current'
        if (Test-Path -LiteralPath $currentLink) {
            return (Get-Item -LiteralPath $currentLink -Force -ErrorAction SilentlyContinue).LastWriteTime
        }
        $versionDirectory = Get-ChildItem -LiteralPath $AppPath -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'current' } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($versionDirectory) { return $versionDirectory.LastWriteTime }
    } catch { }
    return [datetime]::MinValue
}

function Get-FolderSize {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    try {
        $measure = Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum
        if ($measure.Sum) { return [int64]$measure.Sum }
    } catch { }
    return [int64]0
}

function Format-Bytes {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N2} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N2} KB' -f ($Bytes / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Get-AppOldVersions {
    param(
        [Parameter(Mandatory = $true)][string]$AppDir,
        [string]$ActiveVersion = ''
    )
    if (-not (Test-Path -LiteralPath $AppDir)) { return @() }
    $dirs = @(Get-ChildItem -LiteralPath $AppDir -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'current' -and $_.Name -ne $ActiveVersion } |
        Sort-Object LastWriteTime -Descending)

    $results = foreach ($d in $dirs) {
        $size = Get-FolderSize -Path $d.FullName
        [PSCustomObject]@{
            Version     = $d.Name
            FullName    = $d.FullName
            LastWrite   = $d.LastWriteTime
            SizeBytes   = $size
            SizeFormatted = (Format-Bytes -Bytes $size)
        }
    }
    return @($results)
}

function Get-InstalledApps {
    param([switch]$ForceRefresh)
    if (-not $ForceRefresh -and $null -ne $script:CachedInstalledApps) {
        return $script:CachedInstalledApps
    }
    $appsPath = Join-Path $script:ScoopRoot 'apps'
    if (-not (Test-Path $appsPath)) {
        $script:CachedInstalledApps = @()
        return @()
    }
    $script:CachedInstalledApps = @(Get-ChildItem -LiteralPath $appsPath -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'scoop' } |
        Sort-Object Name)
    return $script:CachedInstalledApps
}

function Get-HeldApps {
    param([switch]$ForceRefresh)
    if (-not $ForceRefresh -and $null -ne $script:CachedHeldApps) {
        return $script:CachedHeldApps
    }
    $held = @(
        foreach ($app in (Get-InstalledApps)) {
            $installJsonPath = Join-Path $app.FullName 'current\install.json'
            if (-not (Test-Path -LiteralPath $installJsonPath)) {
                $installJsonPath = Join-Path $app.FullName 'install.json'
            }
            if (Test-Path -LiteralPath $installJsonPath) {
                try {
                    $meta = Get-Content -LiteralPath $installJsonPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                    if ($meta.hold -eq $true) { $app.Name }
                } catch { }
            }
        }
    ) | Select-Object -Unique

    $script:HeldApps = @($held)
    $script:CachedHeldApps = $script:HeldApps
    $script:HeldAppsAvailable = $true
    return $script:HeldApps
}

function Get-BucketNames {
    $bucketPath = Join-Path $script:ScoopRoot 'buckets'
    if (-not (Test-Path -LiteralPath $bucketPath)) { return @() }
    return @(Get-ChildItem -LiteralPath $bucketPath -Directory -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name | Sort-Object)
}

function Show-AppChoices {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [string[]]$Apps
    )

    Write-Host $Label -ForegroundColor Yellow
    if (-not $Apps -or $Apps.Count -eq 0) {
        Write-Host '(nessuna voce disponibile)' -ForegroundColor DarkGray
    } else {
        Write-Host ($Apps -join ', ') -ForegroundColor Cyan
    }
    Write-Host ''
}

function Get-Status {
    $result = Invoke-ScoopCommand -Arguments @('status')
    $output = @($result.Output)
    $script:LastStatus = $output
    $script:LastStatusTime = Get-Date

    $updateApps = @(
        foreach ($line in $output) {
            $trimmed = $line.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
            if ($trimmed -match '^(Name\b|[-\s]+$|Scoop\b|No updates|Everything is up to date)') { continue }
            $columns = @($trimmed -split '\s+')
            if ($columns.Count -ge 3 -and
                $columns[0] -match '^[A-Za-z0-9][A-Za-z0-9._+-]*$' -and
                $columns[1] -notmatch '^-+$' -and $columns[2] -notmatch '^-+$') {
                $columns[0]
            }
        }
    ) | Select-Object -Unique
    $script:UpdateApps = @($updateApps)
    $script:LastStatusCount = $script:UpdateApps.Count
    return $output
}

function Invoke-Scoop {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$Description = 'Operazione Scoop'
    )

    Write-Host "`n>> $Description" -ForegroundColor Cyan
    $commandText = 'scoop ' + ($Arguments -join ' ')
    Show-CommandPreview -Command $commandText
    $result = Invoke-ScoopCommand -Arguments $Arguments

    if ($result.Output.Count -gt 0) {
        $result.Output | ForEach-Object { Write-Host $_ }
    } else {
        Write-Host '(Nessun output restituito dal comando.)' -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host ("Exit code: {0}" -f $result.ExitCode) -ForegroundColor DarkGray
    if ($result.Success) {
        Write-Host '[OK] Operazione terminata.' -ForegroundColor Green
    } else {
        Write-Host '[ERR] Scoop ha segnalato un problema. Controlla il messaggio qui sopra.' -ForegroundColor Yellow
    }
    Pause-Menu
}

function Confirm-Action {
    param([string]$Message)
    $answer = (Read-StyledInput -Prompt "$Message [S/N]").Trim()
    return ($answer -match '^(s|si|sì)$')
}

function Read-AppName {
    param([string]$Prompt = 'Nome applicazione (es. extras/vscode)')
    $name = (Read-StyledInput -Prompt $Prompt).Trim()

    if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*(/[A-Za-z0-9][A-Za-z0-9._+-]*)?(@[A-Za-z0-9._+-]+)?$') {
        Write-Host "Nome non valido o vuoto." -ForegroundColor Yellow
        return $null
    }
    return $name
}

function Show-Dashboard {
    Show-Header
    $w = Get-UiWidth

    $apps = @(Get-InstalledApps)
    $buckets = @(Get-BucketNames)
    $heldApps = @(Get-HeldApps)
    $scoopVersion = 'non rilevata'
    $changelog = Join-Path $script:ScoopRoot 'apps\scoop\current\CHANGELOG.md'
    if (Test-Path -LiteralPath $changelog) {
        $versionLine = Select-String -LiteralPath $changelog -Pattern '^## \[(v[0-9][^\]]*)\]' | Select-Object -First 1
        if ($versionLine -and $versionLine.Matches.Count -gt 0) {
            $scoopVersion = $versionLine.Matches[0].Groups[1].Value
        }
    }

    $rootDisplay = $script:ScoopRoot
    $maxRoot = [Math]::Max(24, $w - 26)
    if ($rootDisplay.Length -gt $maxRoot) { $rootDisplay = '...' + $rootDisplay.Substring($rootDisplay.Length - ($maxRoot - 3)) }
    $updText = if ($null -ne $script:LastStatusCount) {
        "{0} (controllo {1})" -f $script:LastStatusCount, $script:LastStatusTime.ToString('HH:mm')
    } else { 'non controllati' }

    Write-BoxTop -Width $w -Title 'SYSTEM STATUS' -Color Cyan
    Write-BoxLine -Text ("  Scoop          : {0}" -f $scoopVersion) -Width $w -TextColor Gray
    Write-BoxLine -Text ("  Applicazioni   : {0}" -f $apps.Count) -Width $w -TextColor Gray
    Write-BoxLine -Text ("  Bucket         : {0}" -f $buckets.Count) -Width $w -TextColor Gray
    Write-BoxLine -Text ("  App in hold    : {0} [HOLD]" -f $heldApps.Count) -Width $w -TextColor Yellow
    Write-BoxLine -Text ("  Aggiornamenti  : {0}" -f $updText) -Width $w -TextColor $(if ($script:LastStatusCount -gt 0) { 'Yellow' } else { 'Green' })
    Write-BoxLine -Text ("  Root           : {0}" -f $rootDisplay) -Width $w -TextColor DarkGray
    Write-BoxBottom -Width $w -Color Cyan
    Write-Host ''

    Write-BoxTop -Width $w -Title 'MENU PRINCIPALE' -Color DarkCyan
    Write-BoxLine -Text '  PACCHETTI' -Width $w -TextColor Cyan
    Write-BoxLine -Text '   1  Dettaglio Applicazione' -Width $w
    Write-BoxLine -Text '   2  Elenca applicazioni installate' -Width $w
    Write-BoxLine -Text '   3  Cerca applicazione' -Width $w
    Write-BoxLine -Text '   4  Installa applicazione' -Width $w
    Write-BoxLine -Text '   5  Disinstalla applicazione' -Width $w
    Write-BoxDivider -Width $w
    Write-BoxLine -Text '  AGGIORNAMENTI' -Width $w -TextColor Cyan
    Write-BoxLine -Text '   6  Controlla aggiornamenti disponibili' -Width $w
    Write-BoxLine -Text '   7  Aggiorna Scoop, i Bucket e le applicazioni (tutte o singole)' -Width $w
    Write-BoxLine -Text '   8  Gestione blocco aggiornamenti (hold)' -Width $w
    Write-BoxDivider -Width $w
    Write-BoxLine -Text '  CONFIGURAZIONE E MANUTENZIONE' -Width $w -TextColor Cyan
    Write-BoxLine -Text '   9  Gestione bucket' -Width $w
    Write-BoxLine -Text '  10  Pulizia e gestione cache' -Width $w
    Write-BoxLine -Text '  11  Controllo integrità Scoop' -Width $w
    Write-BoxLine -Text '  12  Esporta configurazione in JSON' -Width $w
    Write-BoxLine -Text '  13  Crea collegamento sul desktop' -Width $w
    Write-BoxDivider -Width $w
    Write-BoxLine -Text '  EXTRA' -Width $w -TextColor Cyan
    Write-BoxLine -Text '  14  Cronologia operazioni' -Width $w
    Write-BoxLine -Text '  15  Backup / ripristino configurazione' -Width $w
    Write-BoxLine -Text '  16  Analisi spazio occupato' -Width $w
    Write-BoxDivider -Width $w
    Write-BoxLine -Text '   0  Esci' -Width $w -TextColor Yellow
    Write-BoxBottom -Width $w -Color DarkCyan
    Write-Host ''
}

function Show-Installed {
    Show-SectionHeader -Title 'Applicazioni installate' -Description 'Consulta, filtra e ordina i pacchetti installati localmente.'
    $apps = @(Get-InstalledApps | ForEach-Object {
        [PSCustomObject]@{
            Name        = $_.Name
            Version     = (Get-AppVersion -AppPath $_.FullName)
            LastUpdated = (Get-AppLastUpdated -AppPath $_.FullName)
        }
    })
    if ($apps.Count -eq 0) {
        Write-Host 'Non risultano applicazioni installate.' -ForegroundColor Yellow
        Pause-Menu
        return
    }

    $filter = (Read-StyledInput -Prompt 'Filtro nome (INVIO per tutte)').Trim()
    if ($filter) { $apps = @($apps | Where-Object { $_.Name -like "*$filter*" }) }
    Write-Host ''
    Write-Host 'Ordinamento: [1] Nome  [2] Ultimo aggiornamento'
    $sortChoice = (Read-StyledInput -Prompt 'Seleziona ordinamento (INVIO = nome)').Trim()
    if ($sortChoice -eq '2') { $apps = @($apps | Sort-Object LastUpdated -Descending) }
    else { $apps = @($apps | Sort-Object Name) }

    if ($apps.Count -eq 0) {
        Write-Host 'Nessun pacchetto corrisponde al filtro.' -ForegroundColor Yellow
        Pause-Menu
        return
    }

    $winW = 88
    try { $winW = [Math]::Max(60, [int]$Host.UI.RawUI.WindowSize.Width) } catch { }

    # Limita il box alla larghezza reale della finestra per evitare wrap automatico
    $w = [Math]::Min(120, [Math]::Max(74, $winW - 2))
    $indent = Get-CenterIndent -ContentWidth $w

    # Larghezze interne: | # (4) | APP | AGG (14) | VER | STATO (7) |
    $innerTotal = [Math]::Max(40, $w - 2)
    $numW   = 4
    $dateW  = 14
    $statW  = 7
    $sepsW  = 6 # spazi/separatori interni essenziali
    $flexW  = [Math]::Max(18, $innerTotal - ($numW + $dateW + $statW + $sepsW))
    $nameW  = [Math]::Max(10, [Math]::Floor($flexW * 0.62))
    $verW   = [Math]::Max(8,  $flexW - $nameW)

    $truncate = {
        param([string]$Text, [int]$MaxLen)
        if ($null -eq $Text) { return '' }
        $clean = ($Text -replace '[\r\n\t]+', ' ').Trim()
        if ($clean.Length -le $MaxLen) { return $clean }
        if ($MaxLen -le 1) { return $clean.Substring(0, [Math]::Max(0, $MaxLen)) }
        return ($clean.Substring(0, $MaxLen - 1) + '…')
    }

    $heldApps = @(Get-HeldApps)
    Write-Host ''
    Write-BoxTop -Width $w -Title 'ELENCO INSTALLATE' -Color Cyan

    $hdrContent = (' {0} {1} {2} {3} {4}' -f
        (& $truncate '#' $numW).PadRight($numW),
        (& $truncate 'APPLICAZIONE' $nameW).PadRight($nameW),
        (& $truncate 'AGG.' $dateW).PadRight($dateW),
        (& $truncate 'VERSIONE' $verW).PadRight($verW),
        (& $truncate 'STATO' $statW).PadRight($statW)
    )
    $hdrContent = (& $truncate $hdrContent $innerTotal).PadRight($innerTotal)
    Write-Host ("{0}{1}" -f $indent, $script:Box.V) -ForegroundColor DarkGray -NoNewline
    Write-Host $hdrContent -ForegroundColor Cyan -NoNewline
    Write-Host $script:Box.V -ForegroundColor DarkGray
    Write-BoxDivider -Width $w

    $i = 1
    foreach ($app in $apps) {
        $dateText = if ($app.LastUpdated -gt [datetime]::MinValue) { $app.LastUpdated.ToString('dd/MM/yy HH:mm') } else { '-' }
        if ($heldApps -contains $app.Name) {
            $appStatus = '[HOLD]'
            $appColor = 'Yellow'
        } elseif ($script:UpdateApps -contains $app.Name) {
            $appStatus = '[UPD]'
            $appColor = 'Yellow'
        } elseif ($null -ne $script:LastStatusCount) {
            $appStatus = '[OK]'
            $appColor = 'Green'
        } else {
            $appStatus = '-'
            $appColor = 'Gray'
        }

        $safeNum  = (& $truncate ([string]$i) $numW).PadRight($numW)
        $safeName = (& $truncate $app.Name $nameW).PadRight($nameW)
        $safeDate = (& $truncate $dateText $dateW).PadRight($dateW)
        $safeVer  = (& $truncate $app.Version $verW).PadRight($verW)
        $safeStat = (& $truncate $appStatus $statW).PadRight($statW)

        $leftPart = " $safeNum $safeName $safeDate $safeVer "
        $availForRight = [Math]::Max(0, $innerTotal - $leftPart.Length)
        if ($availForRight -ge $safeStat.Length) {
            $rightPad = ' ' * ($availForRight - $safeStat.Length)
            Write-Host ("{0}{1}" -f $indent, $script:Box.V) -ForegroundColor DarkGray -NoNewline
            Write-Host $leftPart -ForegroundColor Gray -NoNewline
            Write-Host $safeStat -ForegroundColor $appColor -NoNewline
            Write-Host ("{0}{1}" -f $rightPad, $script:Box.V) -ForegroundColor DarkGray
        } else {
            $fullLine = (& $truncate ($leftPart + $safeStat) $innerTotal).PadRight($innerTotal)
            Write-Host ("{0}{1}{2}{1}" -f $indent, $script:Box.V, $fullLine) -ForegroundColor Gray
        }
        $i++
    }

    Write-BoxDivider -Width $w
    Write-BoxLine -Text ("Totale: {0} applicazioni" -f $apps.Count) -Width $w -TextColor White
    Write-BoxBottom -Width $w -Color Cyan
    Pause-Menu
}

function Search-App {
    Show-SectionHeader -Title 'Ricerca applicazioni' -Description 'Cerca un pacchetto nei bucket configurati di Scoop.'
    $buckets = @(Get-BucketNames)
    if ($buckets.Count -gt 0) {
        Show-AppChoices -Label 'Bucket disponibili (opzionale):' -Apps $buckets
    }
    $bucketFilter = (Read-StyledInput -Prompt 'Bucket specifico (INVIO per tutti)').Trim()
    $term = (Read-StyledInput -Prompt "Termine da cercare").Trim()
    if ([string]::IsNullOrWhiteSpace($term)) { return }

    $query = if ($bucketFilter -and $term -notmatch '/') { "$bucketFilter/$term" } else { $term }
    Invoke-Scoop -Arguments @('search', $query) -Description "Ricerca: $query"
}

function Install-App {
    Show-SectionHeader -Title 'Installa applicazione' -Description 'Installa un pacchetto disponibile in uno dei bucket configurati.'
    $app = Read-AppName
    if (-not $app) { return }
    if (Confirm-Action "Installare '$app'?") {
        Invoke-Scoop -Arguments @('install', $app) -Description "Installazione $app"
    }
}

function Uninstall-App {
    Show-SectionHeader -Title 'Disinstalla applicazione' -Description 'Seleziona un pacchetto installato da rimuovere completamente con PURGE.'
    $installedApps = @(Get-InstalledApps | ForEach-Object { $_.Name } | Sort-Object)
    if ($installedApps.Count -eq 0) {
        Write-Host 'Non risultano applicazioni installate.' -ForegroundColor Yellow
        Pause-Menu
        return
    }
    Show-AppChoices -Label 'Applicazioni installate:' -Apps $installedApps
    $app = Read-AppName -Prompt 'Applicazione da disinstallare'
    if (-not $app) { return }
    if ($installedApps -notcontains $app) {
        Write-Host "'$app' non risulta tra le applicazioni installate." -ForegroundColor Yellow
        Pause-Menu
        return
    }
    if (Confirm-Action "Disinstallare '$app' con pulizia PURGE?") {
        Invoke-Scoop -Arguments @('uninstall', '--purge', $app) -Description "Disinstallazione completa (purge) di $app"
    }
}

function Check-Updates {
    Show-SectionHeader -Title 'Controllo aggiornamenti' -Description 'Verifica quali applicazioni installate dispongono di una versione più recente.'
    Show-CommandPreview -Command 'scoop status'
    $output = Get-Status
    $output | ForEach-Object { Write-Host $_ }
    Write-Host ""
    Write-Host ("Righe di aggiornamento individuate: {0}" -f $script:LastStatusCount) -ForegroundColor $(if ($script:LastStatusCount -gt 0) { 'Yellow' } else { 'Green' })
    Pause-Menu
}

function Update-CoreScoop {
    Show-SectionHeader -Title 'Aggiorna Scoop' -Description 'Aggiorna il gestore Scoop.'
    if (Confirm-Action "Aggiornare Scoop?") {
        Invoke-Scoop -Arguments @('update', 'scoop') -Description 'Aggiornamento Scoop'
    }
}

function Update-Buckets {
    Show-SectionHeader -Title 'Aggiorna i Bucket' -Description 'Sincronizza i manifest di tutti i bucket configurati.'
    if (Confirm-Action "Aggiornare tutti i bucket?") {
        Invoke-Scoop -Arguments @('update') -Description 'Aggiornamento bucket'
    }
}

function Update-All {
    Show-SectionHeader -Title 'Aggiorna tutte le applicazioni' -Description 'Installa gli aggiornamenti disponibili per tutti i pacchetti gestiti da Scoop.'
    if (Confirm-Action "Aggiornare TUTTE le applicazioni installate?") {
        Invoke-Scoop -Arguments @('update', '--all') -Description 'Aggiornamento di tutte le applicazioni'
    }
}

function Update-Selected {
    Show-SectionHeader -Title 'Aggiornamento selettivo' -Description 'Scegli se aggiornare normalmente oppure forzare l aggiornamento con --force.'
    Write-Host '  1  Aggiornamento normale'
    Write-Host '  2  Aggiornamento forzato (--force)'
    Write-Host '  0  Indietro'
    $mode = (Read-StyledInput -Prompt 'Seleziona modalità' -Prefix "`n").Trim()

    if ($mode -eq '0' -or [string]::IsNullOrWhiteSpace($mode)) { return }
    if ($mode -notin @('1', '2')) {
        Write-Host 'Scelta non valida.' -ForegroundColor Yellow
        Start-Sleep -Seconds 1
        return
    }

    $forceUpdate = ($mode -eq '2')
    if ($forceUpdate) {
        $eligibleApps = @(Get-InstalledApps | ForEach-Object { $_.Name } | Sort-Object)
        if ($eligibleApps.Count -eq 0) { Write-Host 'Nessuna app installata.' -ForegroundColor Yellow; Pause-Menu; return }
        Show-AppChoices -Label 'Applicazioni installate (aggiornamento forzato):' -Apps $eligibleApps
    } else {
        Show-CommandPreview -Command 'scoop status'
        $null = Get-Status
        if ($script:UpdateApps.Count -eq 0) { Write-Host 'Nessuna app aggiornabile.' -ForegroundColor Green; Pause-Menu; return }
        $eligibleApps = @($script:UpdateApps | Sort-Object)
        Show-AppChoices -Label 'Applicazioni aggiornabili:' -Apps $eligibleApps
    }

    $raw = Read-StyledInput -Prompt 'Applicazioni da aggiornare (separate da virgola)'
    $apps = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($apps.Count -eq 0) { return }

    foreach ($app in $apps) {
        if ($app -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*(/[A-Za-z0-9][A-Za-z0-9._+-]*)?(@[A-Za-z0-9._+-]+)?$') {
            Write-Host "Nome non valido: $app" -ForegroundColor Red; Pause-Menu; return
        }
        $short = if ($app -match '/') { ($app -split '/')[-1] } else { $app }
        if ($eligibleApps -notcontains $app -and $eligibleApps -notcontains $short) {
            Write-Host "'$app' non presente nell'elenco valido." -ForegroundColor Yellow; Pause-Menu; return
        }
    }

    $modeLabel = if ($forceUpdate) { 'forzato (--force)' } else { 'normale' }
    if (Confirm-Action "Eseguire aggiornamento $modeLabel per: $($apps -join ', ')?") {
        foreach ($app in $apps) {
            $args = if ($forceUpdate) { @('update', '--force', $app) } else { @('update', $app) }
            Show-CommandPreview -Command ('scoop ' + ($args -join ' '))
            $result = Invoke-ScoopCommand -Arguments $args
            $result.Output | ForEach-Object { Write-Host $_ }
            Write-Host ($(if ($result.Success) { '[OK]' } else { '[ERR]' }) + " $app (exit $($result.ExitCode))") -ForegroundColor $(if ($result.Success) { 'Green' } else { 'Yellow' })
        }
        Pause-Menu
    }
}

function Update-Menu {
    do {
        Show-SectionHeader -Title 'Aggiorna Scoop, Bucket e Applicazioni' -Description 'Menu unificato per aggiornare Scoop, i bucket, tutte le app o singole applicazioni.'
        Write-Host '  1  Aggiorna Scoop'
        Write-Host '  2  Aggiorna i Bucket'
        Write-Host '  3  Aggiorna tutte le Applicazioni'
        Write-Host '  4  Aggiorna una o più Applicazioni scelte'
        Write-Host '  0  Indietro'
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' { Update-CoreScoop }
            '2' { Update-Buckets }
            '3' { Update-All }
            '4' { Update-Selected }
            '0' { }
            default { Write-Host 'Scelta non valida.' -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Show-BucketList {
    $w = Get-UiWidth
    Show-CommandPreview -Command 'scoop bucket list'
    $buckets = @(& scoop bucket list 2>&1)
    $validBuckets = @($buckets | Where-Object { $_ -and $_.PSObject.Properties['Name'] })
    if ($validBuckets.Count -eq 0) { Write-Host 'Nessun bucket configurato.' -ForegroundColor Yellow; Pause-Menu; return }

    Write-BoxTop -Width $w -Title 'BUCKET CONFIGURATI' -Color Cyan
    foreach ($bucket in ($validBuckets | Sort-Object Name)) {
        Write-BoxLine -Text ("  {0}" -f $bucket.Name) -Width $w -TextColor Yellow
        if ($bucket.Source) { Write-BoxLine -Text ("    Sorgente : {0}" -f $bucket.Source) -Width $w -TextColor Gray }
        if ($null -ne $bucket.Manifests) { Write-BoxLine -Text ("    Manifest : {0}" -f $bucket.Manifests) -Width $w -TextColor Gray }
    }
    Write-BoxDivider -Width $w
    Write-BoxLine -Text ("Totale bucket: {0}" -f $validBuckets.Count) -Width $w -TextColor Green
    Write-BoxBottom -Width $w -Color Cyan
    Pause-Menu
}

function Bucket-Menu {
    do {
        Show-SectionHeader -Title 'Gestione bucket' -Description 'Visualizza, aggiungi o rimuovi le sorgenti da cui Scoop recupera i pacchetti.'
        Write-Host "  1  Elenca bucket"
        Write-Host "  2  Aggiungi bucket"
        Write-Host "  3  Rimuovi bucket"
        Write-Host "  0  Indietro"
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' { Show-BucketList }
            '2' {
                $bucket = (Read-StyledInput -Prompt "Nome bucket").Trim()
                if ($bucket -match '^[A-Za-z0-9][A-Za-z0-9._-]*$' -and (Confirm-Action "Aggiungere il bucket '$bucket'?")) {
                    Invoke-Scoop -Arguments @('bucket', 'add', $bucket) -Description "Aggiunta bucket $bucket"
                }
            }
            '3' {
                Show-AppChoices -Label 'Bucket configurati:' -Apps (Get-BucketNames)
                $bucket = (Read-StyledInput -Prompt "Nome bucket").Trim()
                if ($bucket -match '^[A-Za-z0-9][A-Za-z0-9._-]*$' -and (Confirm-Action "Rimuovere il bucket '$bucket'?")) {
                    Invoke-Scoop -Arguments @('bucket', 'rm', $bucket) -Description "Rimozione bucket $bucket"
                }
            }
            '0' { }
            default { Write-Host "Scelta non valida." -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Hold-Menu {
    do {
        $w = Get-UiWidth
        Show-SectionHeader -Title 'Gestione hold' -Description 'Escludi temporaneamente applicazioni dagli aggiornamenti automatici oppure riabilitale.'
        Write-Host "  1  Visualizza app bloccate"
        Write-Host "  2  Blocca aggiornamenti (singola o elenco separato da virgola)"
        Write-Host "  3  Riabilita aggiornamenti (singola o elenco separato da virgola)"
        Write-Host "  0  Indietro"
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' {
                $heldNames = @(Get-HeldApps -ForceRefresh | Sort-Object)
                Write-BoxTop -Width $w -Title 'APPLICAZIONI IN HOLD' -Color Cyan
                if ($heldNames.Count -eq 0) {
                    Write-BoxLine -Text 'Nessuna applicazione attualmente bloccata.' -Width $w -TextColor Gray
                } else {
                    foreach ($h in $heldNames) { Write-BoxLine -Text ("  [HOLD] {0}" -f $h) -Width $w -TextColor Yellow }
                }
                Write-BoxBottom -Width $w -Color Cyan
                Pause-Menu
            }
            '2' {
                $installedNames = @(Get-InstalledApps | ForEach-Object { $_.Name } | Sort-Object)
                $heldNames = @(Get-HeldApps)
                $availableToHold = @($installedNames | Where-Object { $heldNames -notcontains $_ })
                if ($availableToHold.Count -eq 0) { Write-Host 'Nessuna app disponibile da bloccare.' -ForegroundColor Yellow; Pause-Menu; break }

                Show-AppChoices -Label 'Applicazioni installate (non in hold):' -Apps $availableToHold
                $raw = Read-StyledInput -Prompt 'Applicazioni da bloccare (separate da virgola)'
                $targets = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                if ($targets.Count -eq 0) { break }

                foreach ($t in $targets) {
                    if ($availableToHold -notcontains $t) { Write-Host "Ignorata '$t' (non valida o già in hold)." -ForegroundColor Yellow; continue }
                    if (Confirm-Action "Bloccare '$t'?") {
                        $res = Invoke-ScoopCommand -Arguments @('hold', $t)
                        Write-Host ($(if ($res.Success) { '[OK]' } else { '[ERR]' }) + " hold $t") -ForegroundColor $(if ($res.Success) { 'Green' } else { 'Yellow' })
                    }
                }
                Pause-Menu
            }
            '3' {
                $heldNames = @(Get-HeldApps | Sort-Object)
                if ($heldNames.Count -eq 0) { Write-Host 'Nessuna app attualmente in hold.' -ForegroundColor Yellow; Pause-Menu; break }

                Show-AppChoices -Label 'Applicazioni attualmente in hold:' -Apps $heldNames
                $raw = Read-StyledInput -Prompt 'Applicazioni da riabilitare (separate da virgola)'
                $targets = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                if ($targets.Count -eq 0) { break }

                foreach ($t in $targets) {
                    if ($heldNames -notcontains $t) { Write-Host "Ignorata '$t' (non in hold)." -ForegroundColor Yellow; continue }
                    if (Confirm-Action "Riabilitare '$t'?") {
                        $res = Invoke-ScoopCommand -Arguments @('unhold', $t)
                        Write-Host ($(if ($res.Success) { '[OK]' } else { '[ERR]' }) + " unhold $t") -ForegroundColor $(if ($res.Success) { 'Green' } else { 'Yellow' })
                    }
                }
                Pause-Menu
            }
            '0' { }
            default { Write-Host "Scelta non valida." -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Cleanup-CacheMenu {
    do {
        $w = Get-UiWidth
        Show-SectionHeader -Title 'Pulizia e gestione cache' -Description 'Consulta o svuota la cache download e rimuovi le vecchie versioni installate.'
        Write-BoxTop -Width $w -Title 'ATTENZIONE' -Color Yellow
        Write-BoxLine -Text 'Operazioni GLOBALI: agiscono su TUTTE le app o sull intera cache.' -Width $w -TextColor Yellow
        Write-BoxBottom -Width $w -Color Yellow
        Write-Host ''
        Write-Host '  1  Visualizza contenuto cache'
        Write-Host '  2  Rimuovi cache di download (globale)'
        Write-Host '  3  Rimuovi vecchie versioni (tutte le app)'
        Write-Host '  4  Rimuovi vecchie versioni e cache obsolete (globale)'
        Write-Host '  0  Indietro'
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' { Invoke-Scoop -Arguments @('cache', 'show') -Description 'Contenuto cache' }
            '2' {
                if (Confirm-Action 'Svuotare completamente la cache di download di Scoop?') {
                    Invoke-Scoop -Arguments @('cache', 'rm', '--all') -Description 'Rimozione cache download (globale)'
                }
            }
            '3' {
                if (Confirm-Action 'Rimuovere le vecchie versioni di TUTTE le app?') {
                    Invoke-Scoop -Arguments @('cleanup', '--all') -Description 'Rimozione vecchie versioni (globale)'
                }
            }
            '4' {
                if (Confirm-Action 'Rimuovere vecchie versioni e cache obsolete per TUTTE le app?') {
                    Invoke-Scoop -Arguments @('cleanup', '--all', '--cache') -Description 'Rimozione vecchie versioni e cache obsolete (globale)'
                }
            }
            '0' { }
            default { Write-Host 'Scelta non valida.' -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Export-Configuration {
    Show-SectionHeader -Title 'Esporta configurazione' -Description 'Crea un file JSON con le applicazioni e i bucket esportabili di Scoop.'
    $defaultName = "scoop-export-{0}.json" -f (Get-Date -Format 'yyyyMMdd-HHmmss')
    $path = (Read-StyledInput -Prompt "Percorso file JSON (INVIO per $defaultName)").Trim()
    if ([string]::IsNullOrWhiteSpace($path)) { $path = Join-Path (Get-Location) $defaultName }
    if ((Test-Path -LiteralPath $path) -and -not (Confirm-Action "Il file esiste già. Sovrascrivere?")) { return }

    Show-CommandPreview -Command 'scoop export'
    $exportResult = Invoke-ScoopCommand -Arguments @('export')
    if ($exportResult.Success) {
        $exportResult.Output | Set-Content -LiteralPath $path -Encoding UTF8
        Write-Host "Esportazione completata: $path" -ForegroundColor Green
    } else {
        Write-Host 'Esportazione non riuscita.' -ForegroundColor Red
    }
    Pause-Menu
}

function Create-DesktopShortcut {
    Show-SectionHeader -Title 'Collegamento desktop' -Description 'Crea sul desktop un collegamento per avviare direttamente Scoop Manager.'
    if ([string]::IsNullOrWhiteSpace($PSCommandPath) -or -not (Test-Path -LiteralPath $PSCommandPath)) {
        Write-Host "Avvia lo script da file .ps1 per creare il collegamento." -ForegroundColor Red; Pause-Menu; return
    }
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $shortcutPath = Join-Path $desktop 'Scoop Manager.lnk'
        $powershellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $powershellExe
        $shortcut.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
        $shortcut.WorkingDirectory = Split-Path -Parent $PSCommandPath
        $shortcut.Description = 'Avvia Scoop Manager 3.5'
        $shortcut.IconLocation = "$powershellExe,0"
        $shortcut.Save()
        Write-Host "Collegamento creato: $shortcutPath" -ForegroundColor Green
    } catch {
        Write-Host "Errore: $($_.Exception.Message)" -ForegroundColor Red
    }
    Pause-Menu
}

function Resolve-AppShimPath {
    param([string]$AppName)
    $shimsDir = Join-Path $script:ScoopRoot 'shims'
    foreach ($ext in @('.exe', '.cmd', '.bat', '.ps1', '.shim')) {
        $candidate = Join-Path $shimsDir ($AppName + $ext)
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    $whichResult = Invoke-ScoopCommand -Arguments @('which', $AppName)
    if ($whichResult.Success -and $whichResult.Output.Count -gt 0) {
        return ($whichResult.Output | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1).Trim()
    }
    return '—'
}

function Remove-SelectedOldVersions {
    param(
        [Parameter(Mandatory = $true)][string]$AppName,
        [Parameter(Mandatory = $true)][object[]]$OldVersions
    )

    if (-not $OldVersions -or $OldVersions.Count -eq 0) {
        Write-Host 'Nessuna vecchia versione da rimuovere.' -ForegroundColor Yellow
        Pause-Menu
        return
    }

    Write-Host ''
    Write-Host 'Scegli quali vecchie versioni rimuovere:' -ForegroundColor Yellow
    Write-Host '  [A] Tutte (scoop cleanup)'
    Write-Host '  [numeri separati da virgola] Es. 1,2'
    Write-Host '  [INVIO] Annulla'
    $sel = (Read-StyledInput -Prompt 'Selezione').Trim()
    if ([string]::IsNullOrWhiteSpace($sel)) { return }

    if ($sel -match '^(a|all|tutte)$') {
        if (Confirm-Action "Rimuovere TUTTE le vecchie versioni di '$AppName'?") {
            Invoke-Scoop -Arguments @('cleanup', $AppName) -Description "Cleanup vecchie versioni di $AppName"
        }
        return
    }

    $indices = @($sel -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    $targets = @()
    foreach ($idx in ($indices | Select-Object -Unique)) {
        if ($idx -ge 1 -and $idx -le $OldVersions.Count) {
            $targets += $OldVersions[$idx - 1]
        }
    }

    if ($targets.Count -eq 0) {
        Write-Host 'Nessun indice valido selezionato.' -ForegroundColor Yellow
        Pause-Menu
        return
    }

    $label = ($targets | ForEach-Object { $_.Version }) -join ', '
    if (-not (Confirm-Action "Eliminare definitivamente le versioni [$label] di '$AppName'?")) { return }

    $removed = 0
    foreach ($t in $targets) {
        try {
            if (Test-Path -LiteralPath $t.FullName) {
                Remove-Item -LiteralPath $t.FullName -Recurse -Force -ErrorAction Stop
                Write-OperationLog "DELETE_OLD_VERSION | $AppName $($t.Version) ($($t.SizeFormatted))"
                Write-Host "[OK] Rimossa versione $($t.Version)" -ForegroundColor Green
                $removed++
            }
        } catch {
            Write-Host "[ERR] Impossibile rimuovere $($t.Version): $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    if ($removed -gt 0) { Invalidate-ScoopCache }
    Pause-Menu
}

function Show-AppDetails {
    Show-SectionHeader -Title 'Dettaglio applicazione' -Description 'Scheda tecnica del pacchetto: manifest, shim, persist, vecchie versioni e azioni.'
    $installedApps = @(Get-InstalledApps | ForEach-Object { $_.Name } | Sort-Object)
    if ($installedApps.Count -eq 0) { Write-Host 'Nessuna app installata.' -ForegroundColor Yellow; Pause-Menu; return }

    Show-AppChoices -Label 'Applicazioni installate:' -Apps $installedApps
    $app = Read-AppName -Prompt 'Applicazione da consultare'
    if (-not $app) { Pause-Menu; return }

    $shortName = if ($app -match '/') { ($app -split '/')[-1] } else { $app }
    if ($installedApps -notcontains $shortName -and $installedApps -notcontains $app) {
        Write-Host 'Il pacchetto non risulta installato.' -ForegroundColor Yellow; Pause-Menu; return
    }

    $getProp = { param($obj, [string]$propName) if ($obj -and $obj.PSObject.Properties[$propName]) { $obj.PSObject.Properties[$propName].Value } }

    # Caricamento singolo di info e shim
    $global:LASTEXITCODE = 0
    $rawInfo = @(& scoop info $app 2>&1)
    $infoObj = $rawInfo | Where-Object { $_ -and $_ -isnot [string] -and $_.PSObject.Properties['Name'] } | Select-Object -First 1

    $shimPath = Resolve-AppShimPath -AppName $shortName
    $appDir = Join-Path (Join-Path $script:ScoopRoot 'apps') $shortName
    $persistDir = Join-Path (Join-Path $script:ScoopRoot 'persist') $shortName
    $hasPersist = Test-Path -LiteralPath $persistDir
    $localVersion = if (Test-Path -LiteralPath $appDir) { Get-AppVersion -AppPath $appDir } else { '—' }
    $isHeld = (Get-HeldApps) -contains $shortName
    $hasUpdate = $script:UpdateApps -contains $shortName
    $badge = if ($isHeld) { '[HOLD]' } elseif ($hasUpdate) { '[UPD]' } else { '[OK]' }

    $nameVal        = if ($infoObj) { & $getProp $infoObj 'Name' } else { $shortName }
    $bucketVal      = if ($infoObj) { & $getProp $infoObj 'Source' } else { $null }
    $repoVersion    = if ($infoObj) { & $getProp $infoObj 'Version' } else { $null }
    $descriptionVal = if ($infoObj) { & $getProp $infoObj 'Description' } else { $null }
    $websiteVal     = if ($infoObj) { & $getProp $infoObj 'Website' } else { $null }
    $licenseVal     = if ($infoObj) { & $getProp $infoObj 'License' } else { $null }
    $binariesVal    = if ($infoObj) { & $getProp $infoObj 'Binaries' } else { $null }

    # Cache locale delle vecchie versioni (ricalcolata solo su richiesta o dopo rimozione)
    $oldVersions = @(Get-AppOldVersions -AppDir $appDir -ActiveVersion $localVersion)

    do {
        $w = Get-UiWidth
        $indent = Get-CenterIndent -ContentWidth $w
        Show-SectionHeader -Title 'Dettaglio applicazione' -Description "Scheda per '$shortName'."

        $oldTotalBytes = [int64](($oldVersions | Measure-Object -Property SizeBytes -Sum).Sum)
        $oldSummary = if ($oldVersions.Count -gt 0) {
            "{0} ({1})" -f $oldVersions.Count, (Format-Bytes -Bytes $oldTotalBytes)
        } else { 'nessuna' }

        Write-BoxTop -Width $w -Title 'SCHEDA APPLICAZIONE' -Color Cyan
        Write-BoxLine -Text ("Pacchetto      : {0} {1}" -f $nameVal, $badge) -Width $w -TextColor White
        if ($bucketVal)   { Write-BoxLine -Text ("Bucket / Fonte : {0}" -f $bucketVal) -Width $w -TextColor Gray }
        if ($repoVersion) { Write-BoxLine -Text ("Versione (repo): {0}" -f $repoVersion) -Width $w -TextColor Gray }
        Write-BoxLine -Text ("Versione locale: {0}" -f $localVersion) -Width $w -TextColor Gray
        Write-BoxLine -Text ("Vecchie vers.  : {0}" -f $oldSummary) -Width $w -TextColor $(if ($oldVersions.Count -gt 0) { 'Yellow' } else { 'DarkGray' })
        Write-BoxLine -Text ("Persist        : {0}" -f $(if ($hasPersist) { 'presente' } else { 'no' })) -Width $w -TextColor $(if ($hasPersist) { 'Yellow' } else { 'DarkGray' })
        Write-BoxLine -Text ("Shim / Eseguib.: {0}" -f $shimPath) -Width $w -TextColor Cyan
        if ($binariesVal) { Write-BoxLine -Text ("Binari         : {0}" -f ($binariesVal -join ', ')) -Width $w -TextColor Gray }
        if ($licenseVal)  { Write-BoxLine -Text ("Licenza        : {0}" -f $licenseVal) -Width $w -TextColor Gray }
        if ($websiteVal)  { Write-BoxLine -Text ("Sito web       : {0}" -f $websiteVal) -Width $w -TextColor Cyan }
        if ($descriptionVal){
            Write-BoxDivider -Width $w
            Write-BoxLine -Text $descriptionVal -Width $w -TextColor Gray
        }

        if ($oldVersions.Count -gt 0) {
            Write-BoxDivider -Width $w
            Write-BoxLine -Text 'VERSIONI INSTALLATE PRECEDENTI:' -Width $w -TextColor Yellow
            $idx = 1
            foreach ($ov in $oldVersions) {
                $dt = if ($ov.LastWrite -gt [datetime]::MinValue) { $ov.LastWrite.ToString('dd/MM/yy') } else { '—' }
                Write-BoxLine -Text ("  [{0}] {1,-16} {2,10}  ({3})" -f $idx, $ov.Version, $ov.SizeFormatted, $dt) -Width $w -TextColor Gray
                $idx++
            }
        }
        Write-BoxBottom -Width $w -Color Cyan

        Write-Host ("{0}  Comandi: scoop info {1} | scoop which {2}" -f $indent, $app, $shortName) -ForegroundColor DarkGray
        Write-Host ""
        Write-Host ("{0}  1  Aggiorna applicazione" -f $indent)
        Write-Host ("{0}  2  Cancella cache" -f $indent)
        Write-Host ("{0}  3  Cancella vecchie versioni (selezionate o tutte)" -f $indent)
        Write-Host ("{0}  4  Apri pagina home (scoop home)" -f $indent)
        Write-Host ("{0}  5  Ripristina shim / link (scoop reset)" -f $indent)
        Write-Host ("{0}  0  Esci" -f $indent) -ForegroundColor Yellow

        $actionChoice = (Read-StyledInput -Prompt 'Seleziona azione' -Prefix "$indent  ").Trim()

        switch ($actionChoice) {
            '1' {
                if (Confirm-Action "Aggiornare '$shortName'?") {
                    Invoke-Scoop -Arguments @('update', $shortName) -Description "Aggiornamento $shortName"
                    $localVersion = if (Test-Path -LiteralPath $appDir) { Get-AppVersion -AppPath $appDir } else { $localVersion }
                    $oldVersions = @(Get-AppOldVersions -AppDir $appDir -ActiveVersion $localVersion)
                }
            }
            '2' {
                if (Confirm-Action "Cancellare la cache di '$shortName'?") {
                    Invoke-Scoop -Arguments @('cache', 'rm', $shortName) -Description "Cache $shortName"
                }
            }
            '3' {
                Remove-SelectedOldVersions -AppName $shortName -OldVersions $oldVersions
                $localVersion = if (Test-Path -LiteralPath $appDir) { Get-AppVersion -AppPath $appDir } else { $localVersion }
                $oldVersions = @(Get-AppOldVersions -AppDir $appDir -ActiveVersion $localVersion)
            }
            '4' { Invoke-Scoop -Arguments @('home', $app) -Description "Home $app" }
            '5' { if (Confirm-Action "Eseguire scoop reset su '$shortName'?") { Invoke-Scoop -Arguments @('reset', $shortName) -Description "Reset $shortName" } }
            '0' { }
            default { Write-Host 'Scelta non valida.' -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($actionChoice -eq '0')
}

function Show-OperationHistory {
    do {
        Show-SectionHeader -Title 'Cronologia operazioni' -Description 'Consulta o mantieni in ordine il file di log delle operazioni Scoop.'
        $logPath = Join-Path $PSScriptRoot 'Logs\ScoopManager.log'
        if (-not (Test-Path -LiteralPath $logPath)) {
            Write-Host 'La cronologia è ancora vuota.' -ForegroundColor DarkGray
        } else {
            Get-Content -LiteralPath $logPath -Tail 60 | ForEach-Object {
                if ($_ -match 'RESULT\s+\| ExitCode=0') { Write-Host $_ -ForegroundColor Green }
                elseif ($_ -match 'RESULT\s+\| ExitCode=') { Write-Host $_ -ForegroundColor Yellow }
                else { Write-Host $_ -ForegroundColor Gray }
            }
        }
        Write-Host ''
        Write-Host '  1  Mantieni solo ultime 200 righe (rotazione)'
        Write-Host '  2  Svuota file di log'
        Write-Host '  0  Indietro'
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' {
                if (Test-Path -LiteralPath $logPath) {
                    $keep = @(Get-Content -LiteralPath $logPath -Tail 200)
                    $keep | Set-Content -LiteralPath $logPath -Encoding UTF8
                    Write-Host 'Log troncato alle ultime 200 righe.' -ForegroundColor Green
                    Pause-Menu
                }
            }
            '2' {
                if ((Test-Path -LiteralPath $logPath) -and (Confirm-Action 'Svuotare il log?')) {
                    Clear-Content -LiteralPath $logPath
                    Write-Host 'Log svuotato.' -ForegroundColor Green
                    Pause-Menu
                }
            }
            '0' { }
        }
    } until ($choice -eq '0')
}

function Backup-RestoreMenu {
    do {
        $w = Get-UiWidth
        Show-SectionHeader -Title 'Backup e ripristino' -Description 'Esporta app e bucket in JSON oppure ripristina con anteprima delle differenze.'
        Write-Host '  1  Crea backup JSON'
        Write-Host '  2  Ripristina da backup JSON (con riepilogo)'
        Write-Host '  0  Indietro'
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()
        switch ($choice) {
            '1' {
                $defaultName = 'scoop-backup-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
                $path = (Read-StyledInput -Prompt "Percorso backup (INVIO per $defaultName)").Trim()
                if ([string]::IsNullOrWhiteSpace($path)) { $path = Join-Path $PSScriptRoot $defaultName }
                if ((Test-Path -LiteralPath $path) -and -not (Confirm-Action 'Il file esiste già. Sovrascrivere?')) { break }
                $result = Invoke-ScoopCommand -Arguments @('export')
                if ($result.Success) {
                    $result.Output | Set-Content -LiteralPath $path -Encoding UTF8
                    Write-Host "Backup creato: $path" -ForegroundColor Green
                } else { Write-Host 'Backup non riuscito.' -ForegroundColor Red }
                Pause-Menu
            }
            '2' {
                $path = (Read-StyledInput -Prompt 'Percorso completo del backup JSON').Trim().Trim('"')
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Host 'File non trovato.' -ForegroundColor Yellow; Pause-Menu; break }
                try { $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop }
                catch { Write-Host 'JSON non valido.' -ForegroundColor Red; Pause-Menu; break }

                $bkBuckets = @($data.buckets | ForEach-Object { $_.Name } | Where-Object { $_ })
                $bkApps    = @($data.apps    | ForEach-Object { $_.Name } | Where-Object { $_ })
                $curBuckets = @(Get-BucketNames)
                $curApps    = @(Get-InstalledApps | ForEach-Object { $_.Name })
                $missingBuckets = @($bkBuckets | Where-Object { $curBuckets -notcontains $_ })
                $missingApps    = @($bkApps    | Where-Object { $curApps    -notcontains $_ })

                Write-BoxTop -Width $w -Title 'RIEPILOGO BACKUP' -Color Cyan
                Write-BoxLine -Text ("  Bucket nel backup : {0} (mancanti: {1})" -f $bkBuckets.Count, $missingBuckets.Count) -Width $w -TextColor Gray
                Write-BoxLine -Text ("  App nel backup    : {0} (mancanti: {1})" -f $bkApps.Count, $missingApps.Count) -Width $w -TextColor Gray
                Write-BoxBottom -Width $w -Color Cyan

                if (Confirm-Action 'Eseguire scoop import con questo file?') {
                    Invoke-Scoop -Arguments @('import', $path) -Description 'Ripristino configurazione da JSON'
                }
            }
            '0' { }
            default { Write-Host 'Scelta non valida.' -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Show-DiskAnalysis {
    $w = Get-UiWidth
    Show-SectionHeader -Title 'Analisi spazio occupato' -Description 'Stima lo spazio occupato da cache e vecchie versioni delle applicazioni.'
    $cachePath = Join-Path $script:ScoopRoot 'cache'
    $oldVersionBytes = [int64]0
    $oldVersionCount = 0
    foreach ($appDirectory in (Get-InstalledApps)) {
        $activeVer = Get-AppVersion -AppPath $appDirectory.FullName
        foreach ($ov in (Get-AppOldVersions -AppDir $appDirectory.FullName -ActiveVersion $activeVer)) {
            $oldVersionCount++
            $oldVersionBytes += $ov.SizeBytes
        }
    }
    $cacheBytes = Get-FolderSize -Path $cachePath

    Write-BoxTop -Width $w -Title 'RISULTATI' -Color Cyan
    Write-BoxLine -Text ("  Vecchie versioni rilevate : {0}" -f $oldVersionCount) -Width $w -TextColor Gray
    Write-BoxLine -Text ("  Spazio vecchie versioni   : {0}" -f (Format-Bytes $oldVersionBytes)) -Width $w -TextColor Yellow
    Write-BoxLine -Text ("  Spazio cache download     : {0}" -f (Format-Bytes $cacheBytes)) -Width $w -TextColor Yellow
    Write-BoxLine -Text ("  Recuperabile (stima)      : {0}" -f (Format-Bytes ($oldVersionBytes + $cacheBytes))) -Width $w -TextColor Green
    Write-BoxBottom -Width $w -Color Cyan
    Pause-Menu
}

function Run-Checkup {
    Show-SectionHeader -Title 'Controllo integrità Scoop' -Description 'Esegue i controlli diagnostici integrati per individuare possibili problemi di configurazione.'
    Invoke-Scoop -Arguments @('checkup') -Description 'Controllo integrità Scoop'
}

function Main {
    do {
        Show-Dashboard
        $choice = (Read-StyledInput -Prompt "Seleziona un'operazione" -Prefix '  ').Trim()

        switch ($choice) {
            '1'  { Show-AppDetails }
            '2'  { Show-Installed }
            '3'  { Search-App }
            '4'  { Install-App }
            '5'  { Uninstall-App }
            '6'  { Check-Updates }
            '7'  { Update-Menu }
            '8'  { Hold-Menu }
            '9'  { Bucket-Menu }
            '10' { Cleanup-CacheMenu }
            '11' { Run-Checkup }
            '12' { Export-Configuration }
            '13' { Create-DesktopShortcut }
            '14' { Show-OperationHistory }
            '15' { Backup-RestoreMenu }
            '16' { Show-DiskAnalysis }
            '0'  { Write-Host "`nChiusura Scoop Manager. A presto!" -ForegroundColor Cyan }
            default { Write-Host "`nScelta non valida." -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

Main