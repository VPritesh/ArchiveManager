<#
.SYNOPSIS
Safely archives files from multiple source locations to destination archive folders
using a robust three‑phase process: COPY → VERIFY → DELETE.
Files are not deleted from the source until validation is complete at the destination.

.DESCRIPTION
This script processes one or more archive “environments” defined in a JSON configuration file.
Each environment includes source and destination paths, exclusion rules, days-old filtering,
and optional flags. The steps:

1. COPY:     Robocopy files older than DaysOld, with robust options, without immediate delete.
2. VERIFY:   Match file size and LastWriteTimeUtc at destination; optionally check SHA-256 hash.
3. DELETE:   Only upon successful verification is the source file removed.

No file is deleted from the source unless a validated copy exists at the destination.
A test mode is available which outputs commands and steps without making changes.
All actions are logged and the process can safely be re-run.
#>
function Invoke-ArchiveMove {
    param(
        [string]$configPath,
        [switch]$TestMode
    )

    # Load JSON config
    try {
        $config = Get-Content $configPath -Raw | ConvertFrom-Json
    } catch {
        Write-Host "Failed to load JSON config from $configPath" -ForegroundColor Red
        return
    }

    # Verify configuration
    $envs = $config.PSObject.Properties.Name
    Write-Host "Loaded $($envs.Count) environments: $($envs -join ', ')" -ForegroundColor Cyan

    foreach ($envName in $envs) {
        $envConfig = $config.$envName

        Write-Host "`nProcessing environment: $envName" -ForegroundColor Green
        
        # Extract config values
        $sourcePath        = $envConfig.sourcePath
        $destinationPath   = $envConfig.destinationPath
        $excludedDirs      = $envConfig.excludedDirs
        $reportPath        = $envConfig.reportPath
        $daysOld           = $envConfig.DaysOld

        # Configurable/default values
        $maxDegreeParallel = $envConfig.maxDegreeParallel
        $retries           = $envConfig.retries
        $waitSeconds       = $envConfig.waitSeconds
        $useChecksums      = $envConfig.useChecksums
        $copyAcl           = $envConfig.copyAcl
        $useBackupMode     = $envConfig.useBackupMode

        # Defaults if not provided
        if (-not $maxDegreeParallel) { $maxDegreeParallel = 8 }
        if (-not $retries)           { $retries = 2 }
        if (-not $waitSeconds)       { $waitSeconds = 5 }
        if ($null -eq $useChecksums) { $useChecksums = $false }
        if ($null -eq $copyAcl)      { $copyAcl = $false }
        if ($null -eq $useBackupMode){ $useBackupMode = $false }

        if (-not (Test-Path $sourcePath)) {
            Write-Host "Source path not found: $sourcePath" -ForegroundColor Yellow
            continue
        }

        # Ensure destination and report paths exist
        if (-not (Test-Path $destinationPath)) { New-Item -ItemType Directory -Path $destinationPath -Force | Out-Null }
        if (-not (Test-Path $reportPath))      { New-Item -ItemType Directory -Path $reportPath      -Force | Out-Null }

        # Build timestamp and report filename
        $timestamp  = (Get-Date -Format "yyyy-MM-dd_HH-mm-ss")
        $reportFile = Join-Path $reportPath "${envName}_${timestamp}.txt"

        $source = ('"{0} "' -f $sourcePath.TrimEnd('\'))
        $dest   = ('"{0}"' -f $destinationPath)
        $log    = ('"{0}"' -f $reportFile)

        # Robocopy COPY args (no /MOV!)
        $copySwitches = @(
            '/E'
            "/MINAGE:$daysOld"
            '/Z'
            '/FFT'
            '/R:' + $retries
            '/W:' + $waitSeconds
            '/NFL'
            '/NDL'
            '/NP'
            '/TEE'
            "/LOG:$log"
        )

        $copySwitches += '/DCOPY:T'
        if ($copyAcl) {
            $copySwitches += '/COPY:DATSO'
        } else {
            $copySwitches += '/COPY:DAT'
        }
        if ($maxDegreeParallel -gt 1) {
            $copySwitches += "/MT:$maxDegreeParallel"
        }
        if ($useBackupMode) {
            $copySwitches += '/ZB'
        }
        if ($excludedDirs -and $excludedDirs.Count -gt 0) {
            foreach ($dir in $excludedDirs) {
                if (-not [string]::IsNullOrWhiteSpace($dir)) {
                    $copySwitches += ('/XD "{0}"' -f $dir)
                }
            }
        }

        # 1. COPY
        $robocopyArgs = @($source, $dest) + $copySwitches

        if ($TestMode) {
            Write-Host "TEST MODE - COPY Command Preview:" -ForegroundColor Yellow
            Write-Host "robocopy $($robocopyArgs -join ' ')" -ForegroundColor Gray
        } else {
            Write-Host "COPY phase for $envName..." -ForegroundColor Green
            $proc = Start-Process -FilePath "robocopy.exe" -ArgumentList $robocopyArgs -NoNewWindow -PassThru -Wait
            $exitCode = $proc.ExitCode

            if ($exitCode -ge 8) {
                Write-Host "Robocopy COPY failed with exit code $exitCode. See log: $reportFile" -ForegroundColor Red
                continue
            } else {
                Write-Host "Robocopy COPY completed with exit code $exitCode" -ForegroundColor Cyan
            }
        }

        # 2. VERIFY & 3. DELETE
        Write-Host "VERIFY phase (size + timestamp; checksum optional: $useChecksums)..." -ForegroundColor Yellow

        # Exclude roots resolved
        $excludeRoots = @()
        if ($excludedDirs) {
            $excludeRoots = $excludedDirs | ForEach-Object {
                $resolved = Resolve-Path $_ -ErrorAction SilentlyContinue
                if ($resolved) { $resolved } else { $_ }
            }
        }

        function Test-IsExcluded($fullPath, $exDirs) {
            foreach ($ed in $exDirs) {
                if ($fullPath.StartsWith($ed, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
            }
            return $false
        }

        $cutoff = (Get-Date).AddDays(-1 * [int]$daysOld)
        $sourceFiles = Get-ChildItem -Path $sourcePath -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
            $_.LastWriteTime -le $cutoff -and -not (Test-IsExcluded $_.FullName $excludeRoots)
        }

        $verifiedCount = 0
        $deleteCount   = 0
        $failedCount   = 0

        foreach ($s in $sourceFiles) {
            $relative = Resolve-Path $s.FullName | ForEach-Object {
                $_.Path.Substring($sourcePath.TrimEnd('\').Length).TrimStart('\')
            }
            $dFull = Join-Path $destinationPath $relative

            if (-not (Test-Path -LiteralPath $dFull)) {
                $failedCount++
                continue
            }

            $d = Get-Item -LiteralPath $dFull -ErrorAction SilentlyContinue
            if (-not $d) {
                $failedCount++
                continue
            }

            $sameSize = ($s.Length -eq $d.Length)
            $sameTime = ($s.LastWriteTimeUtc -eq $d.LastWriteTimeUtc)
            $isMatch = $sameSize -and $sameTime

            if ($useChecksums -and $isMatch) {
                try {
                    $sHash = (Get-FileHash -LiteralPath $s.FullName -Algorithm SHA256).Hash
                    $dHash = (Get-FileHash -LiteralPath $dFull    -Algorithm SHA256).Hash
                    $isMatch = ($sHash -eq $dHash)
                } catch {
                    $isMatch = $false
                }
            }

            if ($isMatch) {
                $verifiedCount++
                if ($TestMode) { continue }
                try {
                    Remove-Item -LiteralPath $s.FullName -Force
                    $deleteCount++
                } catch {
                    $failedCount++
                }
            } else {
                $failedCount++
            }
        }

        Write-Host ("VERIFY Summary: Verified={0}, Deleted={1}, Failed/Skipped={2}" -f $verifiedCount, $deleteCount, $failedCount) -ForegroundColor Cyan
        if ($TestMode) {
            Write-Host "TEST MODE: No deletions performed. Review log and verification summary." -ForegroundColor Yellow
        } else {
            Write-Host "Environment $envName completed. Log: $reportFile" -ForegroundColor Green
        }
    }
    Write-Host "`nAll environments processed (copy→verify→delete)!" -ForegroundColor Yellow
}

# --------- Launcher ----------
$configPath = "config.json" # <-- Genericize this as needed
$logTimestamp = (Get-Date -Format "yyyy-MM-dd_HH-mm-ss")
$logFile = "ArchiveManager_${logTimestamp}.log"

Write-Host "Starting Archive Pipeline" -ForegroundColor Magenta
Write-Host "Config: $configPath" -ForegroundColor Cyan
Write-Host "Log:    $logFile" -ForegroundColor Cyan

Start-Transcript -Path $logFile -Append | Out-Null

try {
    Invoke-ArchiveMove -configPath $configPath #-TestMode
    Write-Host "`nPIPELINE COMPLETED SUCCESSFULLY!" -ForegroundColor Green
    Write-Host "Review the log file for operation details:" -ForegroundColor Yellow
    Write-Host "    $logFile" -ForegroundColor Yellow
}
catch {
    Write-Error "Pipeline failed: $($_.Exception.Message)"
    Write-Host "Full error details saved to: $logFile" -ForegroundColor Red
}
finally {
    Stop-Transcript | Out-Null
    Write-Host "Transcript closed. Log saved: $logFile" -ForegroundColor Gray
}