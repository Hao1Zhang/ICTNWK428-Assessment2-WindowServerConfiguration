# Maps the Mick and Macks shared network drive.
$driveLetter = "S"
$sharePath = "\\Server1\mickandmacks_share"

try {
    # Check whether the shared folder is accessible.
    if (-not (Test-Path $sharePath)) {
        throw "The shared folder is not accessible."
    }

    # Check whether the drive letter is already in use.
    $existingDrive = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue

    if ($existingDrive) {
        Write-Host "Drive ${driveLetter}: is already in use."
    }
    else {
        # Map the shared folder as a persistent network drive.
        New-PSDrive `
            -Name $driveLetter `
            -PSProvider FileSystem `
            -Root $sharePath `
            -Persist `
            -Scope Global `
            -ErrorAction Stop

        Write-Host "Network drive mapped successfully." -ForegroundColor Green
    }
}
catch {
    Write-Host "Network drive mapping failed: $_" -ForegroundColor Red
}