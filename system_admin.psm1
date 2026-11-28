# Windows Server Administration Module.
# Provides functions to configure and manage Windows Server 2022 for Mick and Macks Pies.

# Records script activities in a log file on the server.
function Write-ActivityLog {
    param(
        $Session, # The remote PowerShell session.
        [string]$Task #The description of the task being performed.
    )

    try {
        Invoke-Command -Session $Session -ScriptBlock {
            param(
                [string]$taskDescription
            )

            $logDirectory = "C:\myLogs"
            $logFile = "$logDirectory\activity.log"

            if (-not (Test-Path $logDirectory)) {
                New-Item -Path $logDirectory -ItemType Directory | Out-Null
            }

            $dateTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            $logMessage = "$dateTime - $taskDescription"

            Add-Content -Path $logFile -Value $logMessage -ErrorAction Stop

            Write-Host "Activity logged successfully."
        } -ArgumentList $Task -ErrorAction Stop
    }
    catch {
        Write-Host "Error writing activity log: $_"
    }
}

Export-ModuleMember -Function Write-ActivityLog