#requires -Version 5.1
<#
    SCOOP MANAGER 3.6.1
    Interfaccia TUI per Scoop - PowerShell puro
    Compatibile con Windows PowerShell 5.1 e PowerShell 7+
#>

$ErrorActionPreference = 'Continue'
$Host.UI.RawUI.WindowTitle = 'Scoop Manager 3.6.1'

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
$script:LastStatusTime = $null
$script:LastStatusSuccess = $false
$script:LastStatusCount = $null
$script:UpdateApps = @()
$script:StatusRows = @()
$script:HeldApps = @()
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
    <#
    .SYNOPSIS
        Determina la larghezza utile della TUI in base alla finestra del terminale, applicando limiti minimi e massimi.
    .DESCRIPTION
        Legge Host.UI.RawUI e restituisce una larghezza sicura; non invoca comandi esterni.
    #>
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
    <#
    .SYNOPSIS
        Calcola gli spazi necessari per centrare un riquadro nella finestra.
    .DESCRIPTION
        Usa Get-UiWidth quando non viene specificata una larghezza e legge le dimensioni di RawUI.
    #>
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
    <#
    .SYNOPSIS
        Disegna il bordo superiore di un riquadro, con titolo opzionale e bordo semplice o doppio.
    .DESCRIPTION
        Usa Get-UiWidth e Get-CenterIndent, quindi scrive i caratteri di cornice con i colori richiesti.
    #>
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
    <#
    .SYNOPSIS
        Disegna il bordo inferiore di un riquadro.
    .DESCRIPTION
        Usa la larghezza e il tipo di bordo selezionati e scrive sulla console.
    #>
    param([int]$Width = 0, [ConsoleColor]$Color = 'DarkCyan', [bool]$Double = $false)
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $bl = if ($Double) { $script:Box.BL2 } else { $script:Box.BL }
    $br = if ($Double) { $script:Box.BR2 } else { $script:Box.BR }
    $h  = if ($Double) { $script:Box.H2  } else { $script:Box.H  }
    Write-Host ("{0}{1}{2}{3}" -f $indent, $bl, ($h * [Math]::Max(1, $Width - 2)), $br) -ForegroundColor $Color
}

function Write-BoxDivider {
    <#
    .SYNOPSIS
        Disegna una linea divisoria interna a un riquadro.
    .DESCRIPTION
        Usa Get-UiWidth se necessario e i caratteri definiti in $script:Box.
    #>
    param([int]$Width = 0, [ConsoleColor]$Color = 'DarkGray', [bool]$Double = $false)
    if ($Width -le 0) { $Width = Get-UiWidth }
    $indent = Get-CenterIndent -ContentWidth $Width
    $ml = if ($Double) { $script:Box.ML2 } else { $script:Box.ML }
    $mr = if ($Double) { $script:Box.MR2 } else { $script:Box.MR }
    $h  = if ($Double) { $script:Box.H2  } else { $script:Box.H  }
    Write-Host ("{0}{1}{2}{3}" -f $indent, $ml, ($h * [Math]::Max(1, $Width - 2)), $mr) -ForegroundColor $Color
}

function Write-BoxLine {
    <#
    .SYNOPSIS
        Scrive una riga di testo all’interno di un riquadro, gestendo colori e larghezza.
    .DESCRIPTION
        Usa Get-UiWidth e Get-CenterIndent; tronca o completa il testo per mantenere l’allineamento.
    #>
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
    Write-Host ("{0}{1}" -f $indent, $v) -ForegroundColor $BorderColor -NoNewline
    Write-Host (" {0} " -f $clean.PadRight($inner)) -ForegroundColor $TextColor -NoNewline
    Write-Host $v -ForegroundColor $BorderColor
}

function Invalidate-ScoopCache {
    <#
    .SYNOPSIS
        Invalida le cache in memoria relative ad applicazioni installate e hold.
    .DESCRIPTION
        Azzera i riferimenti cache così le successive letture recuperano lo stato aggiornato da Scoop.
    #>
    $script:CachedInstalledApps = $null
    $script:CachedHeldApps = $null
}

function Read-StyledInput {
    <#
    .SYNOPSIS
        Acquisisce input da tastiera usando il prompt grafico personalizzato.
    .DESCRIPTION
        Gestisce caratteri, backspace, invio e rendering della riga; sostituisce Read-Host nei menu.
    #>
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
    <#
    .SYNOPSIS
        Attende la pressione di INVIO prima di tornare alla schermata precedente.
    .DESCRIPTION
        Richiama Read-StyledInput per mantenere uniforme lo stile dei prompt.
    #>
    Write-Host ""
    [void](Read-StyledInput -Prompt 'Premi INVIO per tornare al menu')
}

function Show-Header {
    <#
    .SYNOPSIS
        Pulisce lo schermo e disegna il logo e l’intestazione principale.
    .DESCRIPTION
        Richiama Get-UiWidth e le funzioni Write-Box* per comporre la testata.
    #>
    $w = Get-UiWidth
    Clear-Host
    Write-BoxTop -Width $w -Title 'SCOOP MANAGER 3.6.1' -Color DarkCyan -Double $true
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
    <#
    .SYNOPSIS
        Mostra la testata standard di una sezione con titolo e descrizione.
    .DESCRIPTION
        Richiama Show-Header, Get-UiWidth e le funzioni di disegno dei riquadri.
    #>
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
    <#
    .SYNOPSIS
        Aggiunge una voce datata al file di log del programma.
    .DESCRIPTION
        Crea la cartella Logs se manca e scrive in Logs/ScoopManager.log; gli errori di logging non interrompono la TUI.
    #>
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
    <#
    .SYNOPSIS
        Esegue un comando Scoop e restituisce output, codice di uscita ed esito.
    .DESCRIPTION
        Registra comando e risultato con Write-OperationLog, invoca scoop, conserva gli oggetti PowerShell e invalida le cache per le operazioni modificative.
    #>
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $commandText = 'scoop ' + ($Arguments -join ' ')
    Write-OperationLog "COMMAND | $commandText"
    $global:LASTEXITCODE = 0
    $output = @(& scoop @Arguments 2>&1)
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
    <#
    .SYNOPSIS
        Mostra il comando Scoop che sta per essere eseguito.
    .DESCRIPTION
        Usa Get-UiWidth e le funzioni Write-Box*; non esegue il comando.
    #>
    param([string]$Command)
    $w = Get-UiWidth
    Write-Host ''
    Write-BoxTop -Width $w -Title 'COMANDO DA ESEGUIRE' -Color DarkCyan
    Write-BoxLine -Text $Command -Width $w -BorderColor DarkCyan -TextColor White
    Write-BoxBottom -Width $w -Color DarkCyan
    Write-Host ''
}

function Get-AppVersion {
    <#
    .SYNOPSIS
        Individua la versione attiva di un’applicazione installata.
    .DESCRIPTION
        Esamina il collegamento current e, come ripiego, le directory di versione presenti nella cartella dell’app.
    #>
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
    <#
    .SYNOPSIS
        Stima la data dell’ultimo aggiornamento di un’applicazione.
    .DESCRIPTION
        Legge la data del collegamento current o della directory di versione più recente.
    #>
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
    <#
    .SYNOPSIS
        Calcola la dimensione complessiva dei file contenuti in una cartella.
    .DESCRIPTION
        Usa Get-ChildItem ricorsivo e Measure-Object; restituisce zero se il percorso non esiste o non è leggibile.
    #>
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
    <#
    .SYNOPSIS
        Converte una quantità di byte in un valore leggibile in B, KB, MB o GB.
    .DESCRIPTION
        Esegue una conversione numerica senza invocare comandi esterni.
    #>
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N2} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N2} KB' -f ($Bytes / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Get-AppOldVersions {
    <#
    .SYNOPSIS
        Elenca le versioni installate non attive di una specifica applicazione.
    .DESCRIPTION
        Esamina le sottocartelle dell’app, esclude current e la versione attiva e calcola dimensione e data.
    #>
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
    <#
    .SYNOPSIS
        Restituisce l’elenco delle applicazioni installate nell’area Scoop dell’utente.
    .DESCRIPTION
        Legge le directory presenti nella cartella apps e usa la cache in memoria quando disponibile.
    #>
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
    <#
    .SYNOPSIS
        Restituisce i pacchetti per i quali è attivo il blocco degli aggiornamenti.
    .DESCRIPTION
        Legge il campo hold dai file install.json delle applicazioni installate e memorizza il risultato nella cache in memoria.
    #>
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
    return $script:HeldApps
}

function Get-BucketNames {
    <#
    .SYNOPSIS
        Restituisce i nomi dei bucket configurati localmente.
    .DESCRIPTION
        Legge le sottocartelle della directory buckets sotto $script:ScoopRoot.
    #>
    $bucketPath = Join-Path $script:ScoopRoot 'buckets'
    if (-not (Test-Path -LiteralPath $bucketPath)) { return @() }
    return @(Get-ChildItem -LiteralPath $bucketPath -Directory -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name | Sort-Object)
}

function Show-AppChoices {
    <#
    .SYNOPSIS
        Mostra un elenco di nomi di applicazioni o bucket prima di una selezione.
    .DESCRIPTION
        Formatta l’array ricevuto come elenco separato da virgole e gestisce il caso vuoto.
    #>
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
    <#
    .SYNOPSIS
        Esegue il controllo degli aggiornamenti e normalizza i risultati.
    .DESCRIPTION
        Invoca `scoop status` tramite Invoke-ScoopCommand mantenendo gli oggetti
        PowerShell originali. Estrae i campi dei pacchetti, prepara righe
        omogenee per la tabella e aggiorna la cache usata da dashboard e menu.
        In caso di errore invalida il conteggio, così un controllo fallito non
        viene presentato come assenza di aggiornamenti.
    .OUTPUTS
        Restituisce gli oggetti originali prodotti da `scoop status`.
    .NOTES
        Richiama Invoke-ScoopCommand e aggiorna $script:StatusRows,
        $script:UpdateApps e le variabili LastStatus*.
    #>
    $result = Invoke-ScoopCommand -Arguments @('status')
    $output = @($result.Output)
    $script:LastStatusTime = Get-Date
    $script:LastStatusSuccess = $result.Success
    $script:StatusRows = @()

    if (-not $result.Success) {
        $script:UpdateApps = @()
        $script:LastStatusCount = $null
        return $output
    }

    $rows = foreach ($item in $output) {
        if ($null -eq $item -or $item -is [string]) { continue }

        # Scoop restituisce normalmente hashtable/oggetti con queste proprietà.
        if ($item -is [System.Collections.IDictionary]) {
            $name = $item['Name']
            $installed = if ($item['InstalledVersion']) { $item['InstalledVersion'] } else { $item['Installed Version'] }
            $latest = if ($item['LatestVersion']) { $item['LatestVersion'] } else { $item['Latest Version'] }
            $missing = if ($item['MissingDependencies']) { $item['MissingDependencies'] } else { $item['Missing Dependencies'] }
            $info = $item['Info']
        } else {
            $props = $item.PSObject.Properties
            if (-not $props['Name']) { continue }
            $name = $props['Name'].Value
            $installed = if ($props['InstalledVersion']) { $props['InstalledVersion'].Value } elseif ($props['Installed Version']) { $props['Installed Version'].Value } else { $null }
            $latest = if ($props['LatestVersion']) { $props['LatestVersion'].Value } elseif ($props['Latest Version']) { $props['Latest Version'].Value } else { $null }
            $missing = if ($props['MissingDependencies']) { $props['MissingDependencies'].Value } elseif ($props['Missing Dependencies']) { $props['Missing Dependencies'].Value } else { $null }
            $info = if ($props['Info']) { $props['Info'].Value } else { $null }
        }

        if ([string]::IsNullOrWhiteSpace([string]$name)) { continue }
        $notes = @()
        if ($missing) {
            $missingText = if ($missing -is [array]) { $missing -join ', ' } else { [string]$missing }
            if ($missingText -notin @('', '-', '[]')) { $notes += "Dipendenze mancanti: $missingText" }
        }
        if ($info) {
            $infoText = ([string]$info).Trim()
            if ($infoText -and $infoText -notin @('-', 'None')) { $notes += $infoText }
        }
        [PSCustomObject]@{
            Name             = [string]$name
            InstalledVersion = [string]$installed
            LatestVersion    = [string]$latest
            Status           = if ($notes.Count -gt 0) { $notes -join '; ' } else { 'Aggiornamento disponibile' }
        }
    }

    $script:StatusRows = @($rows | Sort-Object Name -Unique)

    # Compatibilità di ripiego per eventuali versioni di Scoop che restituiscono
    # una tabella testuale invece di oggetti strutturati.
    if ($script:StatusRows.Count -eq 0) {
        $textRows = foreach ($line in $output) {
            if ($line -isnot [string]) { continue }
            $trimmed = $line.Trim()
            if (-not $trimmed -or $trimmed -match '^(Name\b|[-\s]+$|Scoop\b|WARN\b|WARNING\b|ERROR\b|No updates|Everything is up to date)') { continue }
            $columns = @($trimmed -split '\s+')
            if ($columns.Count -ge 3 -and $columns[0] -match '^[A-Za-z0-9][A-Za-z0-9._+-]*$') {
                [PSCustomObject]@{
                    Name = $columns[0]
                    InstalledVersion = $columns[1]
                    LatestVersion = $columns[2]
                    Status = 'Aggiornamento disponibile'
                }
            }
        }
        $script:StatusRows = @($textRows | Sort-Object Name -Unique)
    }

    $script:UpdateApps = @($script:StatusRows | ForEach-Object { $_.Name } | Select-Object -Unique)
    $script:LastStatusCount = $script:StatusRows.Count
    return $output
}

function Show-StatusTable {
    <#
    .SYNOPSIS
        Visualizza gli aggiornamenti disponibili in una tabella TUI coerente con gli altri elenchi di Scoop Manager.
    .DESCRIPTION
        Disegna un riquadro centrato con titolo, intestazioni e colonne per applicazione,
        versione installata, versione disponibile e note. Le colonne vengono adattate
        alla larghezza del terminale; le note lunghe vanno a capo senza generare output
        grezzo di PowerShell. Se non ci sono aggiornamenti, mostra il messaggio all'interno
        dello stesso riquadro.
    .PARAMETER Rows
        Elenco di righe normalizzate da Get-Status.
    .NOTES
        Richiama Get-UiWidth, Get-CenterIndent, Write-BoxTop, Write-BoxDivider,
        Write-BoxBottom e usa $script:Box per disegnare i bordi.
    #>
    param([object[]]$Rows = @($script:StatusRows))

    $w = Get-UiWidth -MinWidth 60 -MaxWidth 120
    $innerWidth = [Math]::Max(40, $w - 2)
    $indent = Get-CenterIndent -ContentWidth $w
    $border = $script:Box.V

    Write-Host ''
    Write-BoxTop -Width $w -Title 'AGGIORNAMENTI DISPONIBILI' -Color Cyan

    if (-not $Rows -or $Rows.Count -eq 0) {
        Write-BoxLine -Text '  Nessun aggiornamento disponibile.' -Width $w -TextColor Green
        Write-BoxBottom -Width $w -Color Cyan
        return
    }

    # Tre spazi separano le quattro colonne; la colonna Note usa lo spazio residuo.
    $available = $innerWidth - 4
    $nameW = [Math]::Max(14, [int][Math]::Floor($available * 0.25))
    $installedW = [Math]::Max(10, [int][Math]::Floor($available * 0.17))
    $latestW = [Math]::Max(10, [int][Math]::Floor($available * 0.17))
    $notesW = [Math]::Max(10, $available - $nameW - $installedW - $latestW)

    # Corregge eventuali arrotondamenti e mantiene la somma delle colonne entro il box.
    $columnTotal = $nameW + $installedW + $latestW + $notesW
    if ($columnTotal -gt $available) { $notesW = [Math]::Max(8, $notesW - ($columnTotal - $available)) }

    $truncate = {
        param([string]$Value, [int]$MaxLength)
        $value = if ($null -eq $Value -or [string]::IsNullOrWhiteSpace($Value)) { '-' } else { ([string]$Value -replace '[\r\n\t]+', ' ').Trim() }
        if ($value.Length -gt $MaxLength) {
            if ($MaxLength -le 1) { return $value.Substring(0, $MaxLength) }
            return $value.Substring(0, $MaxLength - 1) + '…'
        }
        return $value
    }

    $writeTableLine = {
        param([string]$Name, [string]$Installed, [string]$Latest, [string]$Notes, [ConsoleColor]$Color = 'Gray')
        $content = (' {0} {1} {2} {3}' -f
            (& $truncate $Name $nameW).PadRight($nameW),
            (& $truncate $Installed $installedW).PadRight($installedW),
            (& $truncate $Latest $latestW).PadRight($latestW),
            (& $truncate $Notes $notesW).PadRight($notesW))
        $content = $content.PadRight($innerWidth)
        Write-Host ("{0}{1}" -f $indent, $border) -ForegroundColor DarkGray -NoNewline
        Write-Host $content -ForegroundColor $Color -NoNewline
        Write-Host $border -ForegroundColor DarkGray
    }

    # Intestazione delle colonne, impaginata con le stesse larghezze dei dati.
    & $writeTableLine 'APPLICAZIONE' 'INSTALLATA' 'DISPONIBILE' 'NOTE' 'Cyan'
    Write-BoxDivider -Width $w -Color DarkCyan

    foreach ($row in $Rows) {
        $name = [string]$row.Name
        $installed = [string]$row.InstalledVersion
        $latest = [string]$row.LatestVersion
        $notes = [string]$row.Status
        if ([string]::IsNullOrWhiteSpace($notes) -or $notes -eq 'Aggiornamento disponibile') { $notes = '-' }

        # Le note vengono mandate a capo; nome e versioni restano allineati sulla prima riga.
        $noteLines = @()
        $remaining = $notes.Trim()
        while ($remaining.Length -gt $notesW) {
            $breakAt = $remaining.LastIndexOf(' ', [Math]::Min($notesW, $remaining.Length - 1))
            if ($breakAt -lt 1) { $breakAt = $notesW }
            $noteLines += $remaining.Substring(0, $breakAt).Trim()
            $remaining = $remaining.Substring($breakAt).Trim()
        }
        $noteLines += $(if ($remaining) { $remaining } else { '-' })

        for ($lineIndex = 0; $lineIndex -lt $noteLines.Count; $lineIndex++) {
            if ($lineIndex -eq 0) {
                & $writeTableLine $name $installed $latest $noteLines[$lineIndex] 'Gray'
            } else {
                & $writeTableLine '' '' '' $noteLines[$lineIndex] 'DarkGray'
            }
        }
    }

    Write-BoxDivider -Width $w -Color DarkCyan
    Write-BoxLine -Text ("Totale: {0} applicazioni aggiornabili" -f $Rows.Count) -Width $w -TextColor Yellow
    Write-BoxBottom -Width $w -Color Cyan
}

function Invoke-Scoop {
    <#
    .SYNOPSIS
        Esegue un comando Scoop mostrando anteprima, output ed esito all’utente.
    .DESCRIPTION
        Richiama Show-CommandPreview, Invoke-ScoopCommand e Pause-Menu.
    #>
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
    <#
    .SYNOPSIS
        Richiede una conferma S/N e restituisce un valore booleano.
    .DESCRIPTION
        Usa Read-StyledInput e accetta le varianti italiane affermative.
    #>
    param([string]$Message)
    $answer = (Read-StyledInput -Prompt "$Message [S/N]").Trim()
    return ($answer -match '^(s|si|sì)$')
}

function Read-AppName {
    <#
    .SYNOPSIS
        Acquisisce e convalida il nome di un pacchetto Scoop.
    .DESCRIPTION
        Usa Read-StyledInput e verifica il formato del nome, includendo bucket e versione opzionali.
    #>
    param([string]$Prompt = 'Nome applicazione (es. extras/vscode)')
    $name = (Read-StyledInput -Prompt $Prompt).Trim()

    if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*(/[A-Za-z0-9][A-Za-z0-9._+-]*)?(@[A-Za-z0-9._+-]+)?$') {
        Write-Host "Nome non valido o vuoto." -ForegroundColor Yellow
        return $null
    }
    return $name
}

function Show-Dashboard {
    <#
    .SYNOPSIS
        Disegna la dashboard con lo stato del sistema e il menu principale.
    .DESCRIPTION
        Raccoglie dati tramite Get-InstalledApps, Get-HeldApps, Get-BucketNames e mostra le opzioni che richiamano Main.
    #>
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
    <#
    .SYNOPSIS
        Mostra le applicazioni installate con versione, data, stato e possibilità di filtro/ordinamento.
    .DESCRIPTION
        Usa Get-InstalledApps, Get-AppVersion, Get-AppLastUpdated, Get-HeldApps e le funzioni di disegno.
    #>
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
        } elseif ($script:LastStatusSuccess) {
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
    <#
    .SYNOPSIS
        Cerca un pacchetto nei bucket configurati.
    .DESCRIPTION
        Usa Get-BucketNames e Read-StyledInput, quindi esegue scoop search tramite Invoke-Scoop.
    #>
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
    <#
    .SYNOPSIS
        Installa un pacchetto scelto dall’utente dopo conferma.
    .DESCRIPTION
        Usa Read-AppName, Confirm-Action e Invoke-Scoop con il sottocomando install.
    #>
    Show-SectionHeader -Title 'Installa applicazione' -Description 'Installa un pacchetto disponibile in uno dei bucket configurati.'
    $app = Read-AppName
    if (-not $app) { return }
    if (Confirm-Action "Installare '$app'?") {
        Invoke-Scoop -Arguments @('install', $app) -Description "Installazione $app"
    }
}

function Uninstall-App {
    <#
    .SYNOPSIS
        Disinstalla un’applicazione installata eliminando anche i dati gestiti da Scoop tramite purge.
    .DESCRIPTION
        Usa Get-InstalledApps, Show-AppChoices, Read-AppName e Confirm-Action; invoca scoop uninstall --purge.
    #>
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
    <#
    .SYNOPSIS
        Controlla e mostra gli aggiornamenti disponibili per le applicazioni.
    .DESCRIPTION
        Esegue `scoop status`, poi presenta i risultati normalizzati in una
        tabella. Gli errori del comando vengono mostrati separatamente e non
        sono confusi con un controllo senza aggiornamenti.
    .NOTES
        Richiama Show-Header, Get-Status, Show-StatusTable e Pause-Menu.
    #>
    Show-SectionHeader -Title 'Controllo aggiornamenti' -Description 'Verifica quali applicazioni installate dispongono di una versione più recente.'
    $output = Get-Status

    if (-not $script:LastStatusSuccess) {
        Write-Host 'Impossibile completare il controllo aggiornamenti.' -ForegroundColor Red
        foreach ($item in ($output | Where-Object { $_ -is [string] })) { Write-Host $item -ForegroundColor Yellow }
        Write-Host 'Controlla il log e l''output di Scoop per maggiori dettagli.' -ForegroundColor DarkGray
    } else {
        # Mantiene visibili gli avvisi informativi emessi da Scoop, senza stampare
        # la rappresentazione grezza degli oggetti che compongono la tabella.
        foreach ($message in ($output | Where-Object { $_ -is [string] })) {
            $text = $message.Trim()
            if ($text -match '^(WARN|WARNING|ERROR)') {
                Write-Host $text -ForegroundColor Yellow
            } elseif ($text -match '^Scoop is up to date') {
                Write-Host $text -ForegroundColor Green
            }
        }
        Show-StatusTable -Rows $script:StatusRows
    }
    Pause-Menu
}

function Update-ScoopAndBuckets {
    <#
    .SYNOPSIS
        Aggiorna il core di Scoop e sincronizza i bucket configurati.
    .DESCRIPTION
        Esegue il comando ufficiale `scoop update` senza argomenti. Scoop
        aggiorna il proprio codice e sincronizza i repository dei bucket;
        non installa gli aggiornamenti delle applicazioni.
    .NOTES
        Richiama Confirm-Action e Invoke-Scoop. L'aggiornamento separato dei
        soli bucket non è esposto da un comando CLI pubblico e supportato.
    #>
    Show-SectionHeader -Title 'Aggiorna Scoop e Bucket' -Description 'Aggiorna il core di Scoop e sincronizza tutti i bucket configurati, senza aggiornare le applicazioni.'
    if (Confirm-Action "Aggiornare Scoop e sincronizzare tutti i bucket?") {
        Invoke-Scoop -Arguments @('update') -Description 'Aggiornamento Scoop e sincronizzazione bucket'
    }
}

function Update-All {
    <#
    .SYNOPSIS
        Aggiorna tutte le applicazioni installate.
    .DESCRIPTION
        Richiede conferma e invoca scoop update --all tramite Invoke-Scoop.
    #>
    Show-SectionHeader -Title 'Aggiorna tutte le applicazioni' -Description 'Installa gli aggiornamenti disponibili per tutti i pacchetti gestiti da Scoop.'
    if (Confirm-Action "Aggiornare TUTTE le applicazioni installate?") {
        Invoke-Scoop -Arguments @('update', '--all') -Description 'Aggiornamento di tutte le applicazioni'
    }
}

function Update-Selected {
    <#
    .SYNOPSIS
        Consente di aggiornare una o più applicazioni selezionate, normalmente o con --force.
    .DESCRIPTION
        Usa Get-InstalledApps, Get-Status, Show-AppChoices e Confirm-Action; invoca scoop update per ciascun pacchetto.
    #>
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
    <#
    .SYNOPSIS
        Mostra il sottomenu dedicato agli aggiornamenti di Scoop e delle applicazioni.
    .DESCRIPTION
        Instrada le scelte verso Update-ScoopAndBuckets, Update-All e Update-Selected.
    #>
    do {
        Show-SectionHeader -Title 'Aggiornamenti' -Description 'Aggiorna Scoop e i bucket insieme, oppure aggiorna tutte le applicazioni o solo quelle selezionate.'
        Write-Host '  1  Aggiorna Scoop e sincronizza i Bucket'
        Write-Host '  2  Aggiorna tutte le Applicazioni'
        Write-Host '  3  Aggiorna una o più Applicazioni scelte'
        Write-Host '  0  Indietro'
        $choice = (Read-StyledInput -Prompt 'Seleziona' -Prefix "`n").Trim()

        switch ($choice) {
            '1' { Update-ScoopAndBuckets }
            '2' { Update-All }
            '3' { Update-Selected }
            '0' { }
            default { Write-Host 'Scelta non valida.' -ForegroundColor Yellow; Start-Sleep -Seconds 1 }
        }
    } until ($choice -eq '0')
}

function Show-BucketList {
    <#
    .SYNOPSIS
        Mostra i bucket configurati e le informazioni disponibili sulle rispettive sorgenti.
    .DESCRIPTION
        Invoca scoop bucket list e formatta i campi restituiti in un riquadro.
    #>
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
    <#
    .SYNOPSIS
        Gestisce l’elenco dei bucket: visualizzazione, aggiunta e rimozione.
    .DESCRIPTION
        Richiama Show-BucketList, Get-BucketNames, Confirm-Action e Invoke-Scoop con scoop bucket add/rm.
    #>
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
    <#
    .SYNOPSIS
        Gestisce il blocco e lo sblocco degli aggiornamenti per singole applicazioni o gruppi.
    .DESCRIPTION
        Usa Get-HeldApps, Get-InstalledApps, Show-AppChoices e Invoke-Scoop con i sottocomandi hold/unhold.
    #>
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
    <#
    .SYNOPSIS
        Gestisce la pulizia della cache di download e delle versioni obsolete.
    .DESCRIPTION
        Calcola gli elementi disponibili e invoca i comandi Scoop di pulizia dopo conferma.
    #>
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
    <#
    .SYNOPSIS
        Esporta la configurazione Scoop in un file JSON.
    .DESCRIPTION
        Invoca scoop export tramite Invoke-ScoopCommand e salva l’output nel percorso scelto.
    #>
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
    <#
    .SYNOPSIS
        Crea un collegamento sul desktop per avviare Scoop Manager.
    .DESCRIPTION
        Individua PowerShell e il percorso dello script, quindi usa WScript.Shell per creare il collegamento.
    #>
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
        $shortcut.Description = 'Avvia Scoop Manager 3.6.1'
        $shortcut.IconLocation = "$powershellExe,0"
        $shortcut.Save()
        Write-Host "Collegamento creato: $shortcutPath" -ForegroundColor Green
    } catch {
        Write-Host "Errore: $($_.Exception.Message)" -ForegroundColor Red
    }
    Pause-Menu
}

function Resolve-AppShimPath {
    <#
    .SYNOPSIS
        Individua il percorso dello shim o dell’eseguibile associato a un’applicazione.
    .DESCRIPTION
        Esamina i metadati e i percorsi dell’app installata per risolvere il comando avviabile.
    #>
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
    <#
    .SYNOPSIS
        Rimuove le versioni precedenti selezionate di un’applicazione.
    .DESCRIPTION
        Mostra le versioni individuate da Get-AppOldVersions, richiede conferma e rimuove le directory selezionate.
    #>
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
    <#
    .SYNOPSIS
        Mostra i dettagli di un’applicazione e offre azioni di manutenzione dedicate.
    .DESCRIPTION
        Usa scoop info/which e le funzioni di versione, dimensione e pulizia; le azioni invocano update, cache rm, cleanup/reset e home.
    #>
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
    <#
    .SYNOPSIS
        Visualizza e gestisce il file di cronologia delle operazioni.
    .DESCRIPTION
        Legge Logs/ScoopManager.log e permette rotazione o svuotamento del file.
    #>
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
    <#
    .SYNOPSIS
        Crea un backup JSON della configurazione Scoop o ripristina un backup esistente.
    .DESCRIPTION
        Usa scoop export/import, Get-BucketNames, Get-InstalledApps e ConvertFrom-Json per l’anteprima.
    #>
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
    <#
    .SYNOPSIS
        Stima lo spazio occupato dalla cache e dalle versioni precedenti delle applicazioni.
    .DESCRIPTION
        Usa Get-InstalledApps, Get-AppVersion, Get-AppOldVersions, Get-FolderSize e Format-Bytes.
    #>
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
    <#
    .SYNOPSIS
        Esegue il controllo diagnostico integrato di Scoop.
    .DESCRIPTION
        Mostra la descrizione della sezione e invoca scoop checkup tramite Invoke-Scoop.
    #>
    Show-SectionHeader -Title 'Controllo integrità Scoop' -Description 'Esegue i controlli diagnostici integrati per individuare possibili problemi di configurazione.'
    Invoke-Scoop -Arguments @('checkup') -Description 'Controllo integrità Scoop'
}

function Main {
    <#
    .SYNOPSIS
        Gestisce il ciclo principale della TUI e instrada le scelte dell’utente.
    .DESCRIPTION
        Richiama Show-Dashboard a ogni iterazione e inoltra ogni voce alla funzione di sezione corrispondente.
    #>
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