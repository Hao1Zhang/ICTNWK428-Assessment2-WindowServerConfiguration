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

# Tests the remote server connection and activity logging.
function Test-ServerConnection {
    param(
        [string]$ServerIP # The IP address of the target server.
    )

    $session = $null

    try {
        # Prompt for server administrator credentials.
        $cred = Get-Credential -Message "Enter the Server Administrator credentials"

        # Establish a remote PowerShell session.
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop

        # Execute a test command on the remote server.
        Invoke-Command -Session $session -ScriptBlock {
            Get-ComputerInfo -Property "CsDNSHostname"
            Get-Date
        } -ErrorAction Stop

        # Record the test activity on the server.
        Write-ActivityLog -Session $session -Task "Testing remote server connection"

        Write-Host "Remote server connection test completed." -ForegroundColor Green
    }
    catch {
        Write-Host "Server connection test failed: $_" -ForegroundColor Red
    }
    finally {
        # Close the remote PowerShell session.
        if ($null -ne $session) {
            Remove-PSSession -Session $session
        }
    }
}

Export-ModuleMember -Function @(
    'Write-ActivityLog',
    'Test-ServerConnection'
)