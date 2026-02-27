# RecoverDisk.psm1

function Recover-Disk {
    <#
    .SYNOPSIS
      Copies all drive-letter volumes from one physical disk to another, using robocopy.

    .DESCRIPTION
      Given physical disk numbers (-From and -To), this command:
        - Finds all partitions on the source disk that have drive letters.
        - Ensures there is at least one destination volume with a drive letter on the destination disk.
          If none exists, it initializes the destination disk (GPT), creates one NTFS volume, and assigns a letter.
        - Checks whether destination free space is sufficient for the total used bytes on source volumes.
        - Copies each source volume root into <SRCLETTER>_copy folders at the root of the destination volume.
        - Writes logs and a concise summary (no per-file listing).

      NOTE: It intentionally skips source partitions without drive letters (EFI/Recovery/hidden).

    .PARAMETER From
      Physical disk number to copy FROM (as shown by Get-Disk, diskpart 'list disk').

    .PARAMETER To
      Physical disk number to copy TO.

    .PARAMETER Threads
      Robocopy multithread count (default 1 [savest]).

    .PARAMETER Retries
      Robocopy retry count per failed file (default 1). Good for flaky disks.

    .PARAMETER WaitSeconds
      Wait between retries (default 1 second).

    .PARAMETER WhatIf
      Dry-run: prints what it would do without making changes.

    .EXAMPLE
      Recover-Disk -From 0 -To 1

    .EXAMPLE
      Recover-Disk -From 0 -To 1 -Threads 16

    .EXAMPLE
      Recover-Disk -From 0 -To 1 -WhatIf
    #>

    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$false)]
        [int]$From,

        [Parameter(Mandatory=$false)]
        [int]$To,

        [Parameter(Mandatory=$false)]
        [int]$Threads = 1,

        [Parameter(Mandatory=$false)]
        [int]$Retries = 1,

        [Parameter(Mandatory=$false)]
        [int]$WaitSeconds = 1,

        [Parameter(Mandatory=$false)]
        [switch]$WhatIf
    )

    function Write-Info($msg) { Write-Host "[INFO] $msg" }
    function Throw-Err($msg) { throw "[ERROR] $msg" }


    function Show-DiskMap {
        Write-Host ""
        Write-Host "Available disks and drive letters:" -ForegroundColor Cyan
        Write-Host ""
        Get-PhysicalDisk

        Get-Disk | ForEach-Object {
            $disk = $_
            Get-Partition -DiskNumber $disk.Number |
                Where-Object DriveLetter |
                ForEach-Object {
                    $vol = Get-Volume -DriveLetter $_.DriveLetter -ErrorAction SilentlyContinue
                    [pscustomobject]@{
                        DiskNumber  = $disk.Number
                        DiskName    = $disk.FriendlyName
                        DiskSerial  = $disk.SerialNumber
                        DriveLetter = $_.DriveLetter
                        VolumeLabel = $vol.FileSystemLabel
                        FileSystem  = $vol.FileSystem
                        SizeGB      = if ($vol) { [math]::Round($vol.Size/1GB, 1) } else { $null }
                        FreeGB      = if ($vol) { [math]::Round($vol.SizeRemaining/1GB, 1) } else { $null }
                    }
                }
        } | Sort-Object DiskNumber, DriveLetter | Format-Table -AutoSize

        Write-Host ""
        Write-Host "Usage:" -ForegroundColor Yellow
        Write-Host "  Recover-Disk -From <diskNo> -To <diskNo> [-WhatIf] [-Threads N] [-Retries N] [-WaitSeconds N]" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Hint: Disk numbers come from 'Get-Disk' (column: Number) or diskpart 'list disk'." -ForegroundColor DarkGray
        Write-Host ""
    }

    # If user asked for help OR didn't specify both From and To -> show mapping + usage
    if ($Help -or -not $PSBoundParameters.ContainsKey('From') -or -not $PSBoundParameters.ContainsKey('To')) {
        Show-DiskMap
        return
    }

    function Get-DiskOrThrow([int]$n) {
        try { Get-Disk -Number $n -ErrorAction Stop }
        catch { Throw-Err "Disk number $n not found. Run: Get-Disk" }
    }

    function Format-Bytes([UInt64]$b) {
        $kb = 1024.0; $mb = $kb*1024; $gb = $mb*1024; $tb = $gb*1024
        if ($b -ge [UInt64]$tb) { return "{0:N2} TiB" -f ($b / $tb) }
        if ($b -ge [UInt64]$gb) { return "{0:N2} GiB" -f ($b / $gb) }
        if ($b -ge [UInt64]$mb) { return "{0:N2} MiB" -f ($b / $mb) }
        if ($b -ge [UInt64]$kb) { return "{0:N2} KiB" -f ($b / $kb) }
        return "$b B"
    }

    function Get-SourceVolumes([int]$diskNo) {
        $parts = Get-Partition -DiskNumber $diskNo -ErrorAction Stop |
                 Where-Object { $_.DriveLetter } |
                 Sort-Object DriveLetter

        if (-not $parts) {
            Throw-Err "Source disk $diskNo has no partitions with drive letters. Nothing to copy."
        }

        $vols = foreach ($p in $parts) {
            $v = Get-Volume -DriveLetter $p.DriveLetter -ErrorAction SilentlyContinue
            if (-not $v) { continue }
            if (-not $v.FileSystem) { continue }
            [pscustomobject]@{
                DriveLetter   = $p.DriveLetter
                Label         = $v.FileSystemLabel
                FileSystem    = $v.FileSystem
                Size          = [UInt64]$v.Size
                SizeRemaining = [UInt64]$v.SizeRemaining
            }
        }

        if (-not $vols) {
            Throw-Err "Source disk $diskNo had drive letters but no usable volumes were found."
        }

        return $vols
    }

    function Ensure-DestinationVolume([int]$diskNo) {
        $disk = Get-DiskOrThrow $diskNo

        if ($disk.IsOffline) {
            if ($WhatIf) { Write-Info "Would set Disk $diskNo Online" }
            else { Set-Disk -Number $diskNo -IsOffline $false | Out-Null }
        }
        if ($disk.IsReadOnly) {
            if ($WhatIf) { Write-Info "Would clear ReadOnly on Disk $diskNo" }
            else { Set-Disk -Number $diskNo -IsReadOnly $false | Out-Null }
        }

        $vol = Get-Partition -DiskNumber $diskNo -ErrorAction SilentlyContinue |
               Where-Object { $_.DriveLetter } |
               ForEach-Object { Get-Volume -DriveLetter $_.DriveLetter -ErrorAction SilentlyContinue } |
               Where-Object { $_ -and $_.DriveLetter } |
               Select-Object -First 1

        if ($vol) { return $vol }

        Write-Info "Destination disk $diskNo has no drive-letter volume; will initialize GPT + create one NTFS volume."

        if ($WhatIf) {
            return [pscustomobject]@{ DriveLetter='?'; FileSystemLabel='(WhatIf)'; SizeRemaining=0; Size=0 }
        }

        $disk = Get-Disk -Number $diskNo
        if ($disk.PartitionStyle -eq 'RAW') {
            Initialize-Disk -Number $diskNo -PartitionStyle GPT -ErrorAction Stop | Out-Null
        }

        $part = New-Partition -DiskNumber $diskNo -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
        Format-Volume -Partition $part -FileSystem NTFS -NewFileSystemLabel "Recovered_$diskNo" -Confirm:$false -ErrorAction Stop | Out-Null
        return Get-Volume -DriveLetter $part.DriveLetter -ErrorAction Stop
    }

    # --- Start ---
    $srcDisk = Get-DiskOrThrow $From
    $dstDisk = Get-DiskOrThrow $To

    Write-Info "Source disk ${From}: $($srcDisk.FriendlyName)"
    Write-Info "Dest   disk ${To}:   $($dstDisk.FriendlyName)"

    $srcVols = Get-SourceVolumes $From
    $srcVolStr = ($srcVols | ForEach-Object { "$($_.DriveLetter): ($($_.Label))" }) -join ", "
    Write-Info "Source volumes: $srcVolStr"

    $dstVol  = Ensure-DestinationVolume $To
    $dstRoot = "$($dstVol.DriveLetter):\"

    if (-not $WhatIf) {
        Write-Info "Destination: $($dstVol.DriveLetter):\  Free=$(Format-Bytes $dstVol.SizeRemaining)"
    }

    # Space check (sum of used bytes on source volumes)
    [UInt64]$totalUsed = 0
    foreach ($v in $srcVols) {
        $used = ($v.Size - $v.SizeRemaining)
        $totalUsed += [UInt64]$used
    }

    if (-not $WhatIf) {
        if ([UInt64]$dstVol.SizeRemaining -lt $totalUsed) {
            Throw-Err "Not enough destination space. Need $(Format-Bytes $totalUsed) but only $(Format-Bytes $dstVol.SizeRemaining) free."
        }
    }

    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $logDir    = Join-Path $dstRoot "Recover-Disk-logs"
    $roboLog   = Join-Path $logDir "robocopy_${From}_to_${To}_${timestamp}.log"
    $summary   = Join-Path $logDir "summary_${From}_to_${To}_${timestamp}.txt"

    if (-not $WhatIf) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }

    $results = New-Object System.Collections.Generic.List[object]

    foreach ($v in $srcVols) {
        $srcLetter = $v.DriveLetter
        $srcPath   = "$srcLetter`:\"
        $dstPath   = Join-Path $dstRoot "${srcLetter}_copy"

        if ($WhatIf) { Write-Info "Would create folder: $dstPath" }
        else { New-Item -ItemType Directory -Path $dstPath -Force | Out-Null }

        # Warm up the source volume (spun-down HDDs can cause robocopy to error out immediately)
        #  - Lightweight directory probe
        #  - Force a metadata read
        #  - Short wait for spin-up
        Get-ChildItem -LiteralPath $srcPath -Force -ErrorAction SilentlyContinue | Out-Null
        try {
            $probe = Join-Path $srcPath "."
            $null = Get-Item -LiteralPath $probe -ErrorAction Stop
        } catch {
            # ignore probe failures; robocopy will report real problems
        }      
        Start-Sleep -Seconds 2

        Write-Info "Copying $srcPath -> $dstPath"

        # Build robocopy args WITHOUT embedding extra quotes.
        # PowerShell will pass each array element as one argument.
        $args = @(
          $srcPath,
          $dstPath,
          "/E",
          "/COPY:DAT",
          "/DCOPY:DAT",
          "/R:$Retries",
          "/W:$WaitSeconds",
          "/MT:$Threads",
          "/XJ",
          "/ZB",
          "/FFT",
          "/XF","pagefile.sys","hiberfil.sys","swapfile.sys","*.tar","*.tar.gz","*.img","*.iso"
          "/XD","System Volume Information","`$Recycle.Bin", "`$WINDOWS.~TMP","`$WINDOWS.~BT","Windows.old","Windows\Temp",
    "Windows\SoftwareDistribution\Download"
          "/BYTES",
          "/LOG+:$roboLog",
          "/TEE"
        )

        if ($WhatIf) {
            Write-Info ("WhatIf: robocopy " + ($args -join " "))
            $exit = 0
        } else {
            $p = Start-Process -FilePath "robocopy.exe" -ArgumentList $args -Wait -PassThru
            $exit = $p.ExitCode
        }

        $ok = ($exit -lt 8)
        $results.Add([pscustomobject]@{
            Source = $srcPath
            Destination = $dstPath
            ExitCode = $exit
            OK = $ok
        }) | Out-Null

        if (-not $ok) {
            Write-Warning "Robocopy failures detected for ${srcLetter}: ExitCode=$exit (>=8). Check $roboLog"
        }
    }

    # Write concise summary
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("Recover-Disk summary")
    $lines.Add("-------------------")
    $lines.Add("From disk: $From ($($srcDisk.FriendlyName))")
    $lines.Add("To disk:   $To   ($($dstDisk.FriendlyName))")
    $lines.Add("Destination root: $dstRoot")
    $lines.Add("Total used on source (approx): $(Format-Bytes $totalUsed)")
    $lines.Add("Robocopy log: $roboLog")
    $lines.Add("")
    $lines.Add("Per-volume results:")
    foreach ($r in $results) {
        $lines.Add(("  {0} -> {1}  ExitCode={2}  OK={3}" -f $r.Source, $r.Destination, $r.ExitCode, $r.OK))
    }
    $worst = ($results | Measure-Object -Property ExitCode -Maximum).Maximum
    $hadErrors = ($results | Where-Object { $_.ExitCode -ge 8 } | Measure-Object).Count -gt 0
    $lines.Add("")
    $lines.Add("Worst robocopy ExitCode: $worst")
    $lines.Add("Had failures (ExitCode>=8): $hadErrors")

    if (-not $WhatIf) {
        $lines | Set-Content -Path $summary -Encoding UTF8
        Write-Info "Summary: $summary"
        Write-Info "Robocopy log: $roboLog"
    } else {
        Write-Info "WhatIf: No logs written."
    }

    if ($hadErrors) {
        Throw-Err "One or more copies reported failures (ExitCode>=8). See $roboLog"
    }

    Write-Info "Done (no robocopy failures)."
}

Export-ModuleMember -Function Recover-Disk