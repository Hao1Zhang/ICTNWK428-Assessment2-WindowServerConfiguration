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

# Installs Active Directory Domain Services and creates the Mick and Macks Pies domain on the remote server.
function Install-DomainController {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP # The IP address of the target server.
    )

    $session = $null
    $domainName = "HZmicksandmacks.local"

    try {
        # Request administrator credentials.
        $cred = Get-Credential -Message "Enter the Server Administrator credentials"

        # Establish a remote PowerShell session.
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop

        # Validate the target operating system and domain membership.
        Invoke-Command -Session $session -ScriptBlock {
            $os = Get-CimInstance Win32_OperatingSystem
            $computer = Get-CimInstance Win32_ComputerSystem

            if ($os.Caption -notlike "*Windows Server 2022*") {
                throw "The target must be Windows Server 2022."
            }

            if ($computer.PartOfDomain) {
                throw "The target already belongs to a domain."
            }
        } -ErrorAction Stop

        # Request the Directory Services Restore Mode password.
        $safeModePassword = Read-Host -Prompt "Enter the DSRM password" -AsSecureString

        # Record the activity on the server.
        Write-ActivityLog -Session $session -Task "Starting Domain Controller configuration"

        # Install Active Directory Domain Services.
        Invoke-Command -Session $session -ScriptBlock {
            $adFeature = Get-WindowsFeature -Name AD-Domain-Services

            if (-not $adFeature.Installed) {
                Install-WindowsFeature -Name AD-Domain-Services `
                    -IncludeManagementTools -ErrorAction Stop
            }
            else {
                Write-Host "Active Directory Domain Services is already installed."
            }
        } -ErrorAction Stop

        Write-ActivityLog -Session $session -Task "Active Directory Domain Services installed"

        # Promote the server to a Domain Controller.
        Invoke-Command -Session $session -ScriptBlock {
            param(
                [string]$domain,
                [SecureString]$password
            )

            Import-Module ADDSDeployment

            Install-ADDSForest `
                -DomainName $domain `
                -InstallDNS `
                -SafeModeAdministratorPassword $password `
                -NoRebootOnCompletion:$true `
                -Force `
                -ErrorAction Stop

        } -ArgumentList $domainName, $safeModePassword -ErrorAction Stop

        # Record the promotion activity before restarting.
        Write-ActivityLog -Session $session -Task "Domain Controller promotion configured for $domainName"

        Write-Host "Domain Controller configuration completed." -ForegroundColor Green
        Write-Host "Restart the server to complete the promotion."
    }
    catch {
        Write-Host "Domain Controller configuration failed: $_" -ForegroundColor Red
    }
    finally {
        if ($null -ne $session) {
            Remove-PSSession -Session $session
        }
    }
}

# Connects to a remote computer within the domain.
function Connect-DomainComputer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ComputerName # The name of the target domain computer.
    )

    $session = $null
    $domainName = "HZmicksandmacks.local"

    try {
        # Check the domain membership of the client computer.
        $computer = Get-CimInstance Win32_ComputerSystem

        if (-not $computer.PartOfDomain) {
            throw "The client computer is not joined to a domain."
        }

        if ($computer.Domain -ne $domainName) {
            throw "The client computer is not joined to $domainName."
        }

        # Request administrator credentials.
        $cred = Get-Credential -Message "Enter the Domain Administrator credentials"

        # Establish a remote PowerShell session.
        $session = New-PSSession -ComputerName $ComputerName `
            -Credential $cred -ErrorAction Stop

        # Check the domain membership of the remote computer.
        $remoteDomain = Invoke-Command -Session $session -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).Domain
        } -ErrorAction Stop

        if ($remoteDomain -ne $domainName) {
            throw "The remote computer is not joined to $domainName."
        }

        # Record the connection activity.
        Write-ActivityLog -Session $session -Task "Remote connection established to $ComputerName"

        Write-Host "Connected to $ComputerName." -ForegroundColor Green
        Write-Host "Type Exit-PSSession to disconnect."

        # Enter the interactive remote session.
        Enter-PSSession -Session $session
    }
    catch {
        Write-Host "Remote connection failed: $_" -ForegroundColor Red
    }
    finally {
        # Remove the remote session.
        if ($null -ne $session) {
            Remove-PSSession -Session $session
        }
    }
}

# Creates Organizational Units from a CSV file.
function New-DomainOU {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The IP address of the Domain
        [Parameter(Mandatory = $true)]
        [string]$CsvPath # The path to the CSV file.
    )

    $session = $null

    try {
        # Check whether the CSV file exists.
        if (-not (Test-Path $CsvPath)) {
            throw "CSV file does not exist."
        }

        # Import CSV data and retrieve unique OU names.
        $users = Import-Csv -Path $CsvPath
        $ouNames = $users | Select-Object -ExpandProperty OU -Unique

        # Request administrator credentials.
        $cred = Get-Credential -Message "Enter the Domain Administrator credentials"

        # Establish a remote PowerShell session.
        $session = New-PSSession -ComputerName $ServerIP -Credential $cred -ErrorAction Stop

        foreach ($ouName in $ouNames) {
            Write-ActivityLog -Session $session -Task "Checking Organizational Unit: $ouName"

            Invoke-Command -Session $session -ScriptBlock {
                param(
                    [string]$name
                )

                Import-Module ActiveDirectory

                $domainPath = "DC=HZmicksandmacks,DC=local"
                $ouPath = "OU=$name,$domainPath"

                # Check whether the OU already exists.
                $existingOU = Get-ADOrganizationalUnit -Filter {
                    DistinguishedName -eq $ouPath
                } -ErrorAction Stop

                if ($existingOU) {
                    Write-Host "OU $name already exists."
                }
                else {
                    # Create the new Organizational Unit.
                    New-ADOrganizationalUnit `
                        -Name $name `
                        -Path $domainPath `
                        -Description "$name Department" `
                        -ProtectedFromAccidentalDeletion $true `
                        -ErrorAction Stop

                    Write-Host "OU $name created successfully." -ForegroundColor Green
                }
            } -ArgumentList $ouName -ErrorAction Stop
        }

        Write-ActivityLog -Session $session -Task "Organizational Unit processing completed"
    }
    catch {
        Write-Host "OU creation failed: $_" -ForegroundColor Red
    }
    finally {
        if ($null -ne $session) {
            Remove-PSSession -Session $session
        }
    }
}

# Joins a remote computer to the Active Directory domain.
function Join-DomainComputer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerIP, # The IP address of the Domain Controller.
        [Parameter(Mandatory = $true)]
        [string]$ComputerIP # The IP address of the target computer.
    )

    $session = $null
    $domainName = "HZmicksandmacks.local"

    try {
        # Request domain administrator credentials.
        $domainCred = Get-Credential -Message "Enter the Domain Administrator credentials"

        # Request target computer administrator credentials.
        $localCred = Get-Credential -Message "Enter the target computer Local Administrator credentials"

        # Establish a connection to the Domain Controller.
        $session = New-PSSession -ComputerName $ServerIP `
            -Credential $domainCred -ErrorAction Stop

        # Check that the server belongs to the assessment domain.
        $serverDomain = Invoke-Command -Session $session -ScriptBlock {
            (Get-CimInstance Win32_ComputerSystem).Domain
        } -ErrorAction Stop

        if ($serverDomain -ne $domainName) {
            throw "The server does not belong to $domainName."
        }

        Write-ActivityLog -Session $session -Task "Checking connectivity to $ComputerIP"

        # Check connectivity from the Domain Controller.
        $isConnected = Invoke-Command -Session $session -ScriptBlock {
            param(
                [string]$targetIP
            )

            Test-Connection -ComputerName $targetIP -Count 2 -Quiet
        } -ArgumentList $ComputerIP -ErrorAction Stop

        if (-not $isConnected) {
            throw "The target computer $ComputerIP is not contactable."
        }

        Write-Host "Target computer is contactable." -ForegroundColor Green

        Write-ActivityLog -Session $session -Task "Joining $ComputerIP to $domainName"

        # Join the target computer to the domain from the server.
        Invoke-Command -Session $session -ScriptBlock {
            param(
                [string]$targetIP,
                [string]$domain,
                $domainCredential,
                $localCredential
            )

            Add-Computer `
                -ComputerName $targetIP `
                -DomainName $domain `
                -Credential $domainCredential `
                -LocalCredential $localCredential `
                -PassThru `
                -Verbose `
                -ErrorAction Stop

        } -ArgumentList $ComputerIP, $domainName, $domainCred, $localCred -ErrorAction Stop

        Write-ActivityLog -Session $session -Task "Domain join command completed for $ComputerIP"

        Write-Host "Domain join command completed." -ForegroundColor Green
        Write-Host "Restart the target computer to complete the domain join."
    }
    catch {
        Write-Host "Domain join failed: $_" -ForegroundColor Red
    }
    finally {
        if ($null -ne $session) {
            Remove-PSSession -Session $session
        }
    }
}